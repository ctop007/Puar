import AppKit
import SQLite3
import XCTest
@testable import Shoubian

@MainActor
final class ScreenshotWorkflowTests: XCTestCase {
    private let size = CGSize(width: 1050, height: 684)
    private let crop = CGRect(x: 48, y: 122, width: 954, height: 492)

    private func paper() throws -> CGImage {
        let cg = try XCTUnwrap(CGContext(data: nil, width: Int(size.width) * 2, height: Int(size.height) * 2,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        cg.scaleBy(x: 2, y: 2)
        cg.setFillColor(CGColor(gray: 0.13, alpha: 1)); cg.fill(CGRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        ("在 Puar 中编辑截图" as NSString).draw(at: CGPoint(x: 300, y: 306),
            withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.white])
        ("sample@example.com" as NSString).draw(at: CGPoint(x: 538, y: 263),
            withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(cg.makeImage())
    }

    private func drag(_ view: NSView, _ points: [CGPoint]) throws {
        let window = try XCTUnwrap(view.window)
        for (index, p) in points.enumerated() {
            let type: NSEvent.EventType = index == 0 ? .leftMouseDown : (index == points.count - 1 ? .leftMouseUp : .leftMouseDragged)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: index,
                clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
    }

    private func press(_ label: String, in selector: RegionSelector) throws {
        let button = try XCTUnwrap(selector.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first { $0.title == label }, label)
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: selector)
        XCTAssertTrue(selector.hitTest(point) === button, label)
        XCTAssertTrue(button.isEnabled, label)
        button.performClick(nil)
    }

    private func evidence(_ selector: RegionSelector, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["SHOUBIAN_CAPTURE_PREVIEWS"] else { return }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        selector.displayIfNeeded()
        let rep = try XCTUnwrap(selector.bitmapImageRepForCachingDisplay(in: selector.bounds))
        selector.cacheDisplay(in: selector.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name))
    }

    func testCaptureSurvivesSpaceSleepAndDisplayRemovalWithoutChangingExportPixels() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = NSPasteboard.withUniqueName()
        let capture = CaptureController(pasteboard: board)
        defer { capture.shutdown(); board.releaseGlobally() }
        capture.recordingEnabled = { true }
        var decisions = 0
        capture.confirmDiscardCapture = { decisions += 1; return false }
        let frame = CGRect(origin: screen.visibleFrame.origin, size: size)
        let panel = capture.showSelector(on: screen, frame: frame, image: try paper(), direct: false)
        let selector = try XCTUnwrap(panel.contentView as? RegionSelector)
        try drag(selector, [crop.origin, CGPoint(x: crop.maxX, y: crop.maxY)])
        try press("标注", in: selector)
        let canvas = try XCTUnwrap(selector.canvas)
        try drag(canvas, [CGPoint(x: 81, y: 300), CGPoint(x: 235, y: 400)])
        let marks = canvas.marks
        let original = try XCTUnwrap(selector.finalImage())
        capture.spaceChanged()
        XCTAssertTrue(panel.contentView === selector)
        capture.prepareForSleep()
        XCTAssertFalse(panel.isVisible)
        capture.restoreAfterWake()
        XCTAssertTrue(panel.isVisible)
        let safe = CGRect(origin: screen.visibleFrame.origin, size: CGSize(width: 777, height: 501))
        capture.handleDisplayChange(originalAvailable: false, visibleFrame: safe)
        XCTAssertTrue(safe.contains(panel.frame))
        XCTAssertEqual(selector.bounds.size, size)
        XCTAssertEqual(canvas.frame, crop)
        XCTAssertEqual(canvas.marks, marks)
        XCTAssertFalse(selector.recordingEnabled())
        XCTAssertTrue(safe.contains(try XCTUnwrap(selector.screenRect(for: crop))))
        XCTAssertEqual(decisions, 0)
        XCTAssertFalse(capture.canLeaveEditors())
        XCTAssertEqual(decisions, 1)
        canvas.undoMark()
        XCTAssertTrue(canvas.marks.isEmpty)
        canvas.redoMark()
        XCTAssertEqual(canvas.marks, marks)
        let restored = try XCTUnwrap(selector.finalImage())
        XCTAssertEqual(original.width, restored.width)
        XCTAssertEqual(original.height, restored.height)
        XCTAssertEqual(original.dataProvider?.data as Data?, restored.dataProvider?.data as Data?)
        selector.onSelect?(crop, .copy)
        XCTAssertNotNil(board.data(forType: .png))
        XCTAssertFalse(panel.isVisible)
    }

    func testUneditedOverlaysCloseOnSpaceOrScreenChange() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let capture = CaptureController()
        defer { capture.shutdown() }
        let frame = CGRect(origin: screen.visibleFrame.origin, size: size)
        let first = capture.showSelector(on: screen, frame: frame, image: try paper(), direct: false)
        capture.spaceChanged()
        XCTAssertFalse(first.isVisible)
        let second = capture.showSelector(on: screen, frame: frame, image: try paper(), direct: false)
        capture.handleDisplayChange(originalAvailable: false, visibleFrame: nil)
        XCTAssertFalse(second.isVisible)
    }

    func testVideoButtonHandsTheExactCropToTheRecorder() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let board = NSPasteboard.withUniqueName()
        let capture = CaptureController(pasteboard: board)
        defer { capture.shutdown(); board.releaseGlobally() }
        let frame = CGRect(origin: screen.visibleFrame.origin, size: size)
        capture.recordingEnabled = { true }
        var selected: CGRect?
        capture.recordSelection = { display, rect, _ in
            XCTAssertEqual(display, screen)
            selected = rect
        }
        let panel = capture.showSelector(on: screen, frame: frame, image: try paper(), direct: false)
        let selector = try XCTUnwrap(panel.contentView as? RegionSelector)
        try drag(selector, [crop.origin, CGPoint(x: crop.maxX, y: crop.maxY)])
        selector.snapshotForSelection = { _ in XCTFail("开始录屏不需要生成截图"); return nil }
        let revision = board.changeCount
        try press("录屏", in: selector)
        XCTAssertEqual(selected, crop.offsetBy(dx: frame.minX, dy: frame.minY))
        XCTAssertEqual(board.changeCount, revision)
        XCTAssertFalse(panel.isVisible)
    }

    func testDoneCommitsCurrentTextAndPastesSameRetinaImageFromHistory() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = NSPasteboard.withUniqueName()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "shoubian.capture-test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            board.releaseGlobally(); defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        defaults.set(true, forKey: ClipPref.history)
        let clips = ClipboardController(defaults: defaults, pasteboard: board, database: folder.appendingPathComponent("clips.sqlite"))
        let capture = CaptureController(pasteboard: board)
        defer { clips.shutdown(); capture.shutdown() }
        capture.didCopyImage = { clips.poll() }
        let frame = CGRect(origin: screen.visibleFrame.origin, size: size)
        let panel = capture.showSelector(on: screen, frame: frame, image: try paper(), direct: false)
        let selector = try XCTUnwrap(panel.contentView as? RegionSelector)
        try drag(selector, [crop.origin, CGPoint(x: crop.maxX, y: crop.maxY)])
        try evidence(selector, name: "selection.png")
        let toolbar = try XCTUnwrap(selector.subviews.compactMap { $0 as? RegionToolbar }.first)
        let before = toolbar.frame
        try press("标注", in: selector)
        let canvas = try XCTUnwrap(selector.canvas)
        try drag(canvas, [CGPoint(x: 81, y: 300), CGPoint(x: 235, y: 400)])
        try press("椭圆", in: selector)
        try drag(canvas, [CGPoint(x: 80, y: 175), CGPoint(x: 224, y: 252)])
        XCTAssertEqual(toolbar.frame, before)
        try evidence(selector, name: "shapes.png")

        try press("箭头", in: selector)
        try drag(canvas, [CGPoint(x: 274, y: 373), CGPoint(x: 552, y: 324)])
        try press("画笔", in: selector)
        let stroke = [CGPoint(x: 328, y: 245), CGPoint(x: 292, y: 239), CGPoint(x: 261, y: 226),
                      CGPoint(x: 243, y: 207), CGPoint(x: 248, y: 188), CGPoint(x: 280, y: 175),
                      CGPoint(x: 341, y: 167), CGPoint(x: 417, y: 165), CGPoint(x: 483, y: 178),
                      CGPoint(x: 499, y: 208), CGPoint(x: 471, y: 232), CGPoint(x: 405, y: 244), CGPoint(x: 337, y: 244)]
        try drag(canvas, stroke)
        XCTAssertEqual(canvas.marks.last?.points, stroke)
        try press("马赛克", in: selector)
        try drag(canvas, [CGPoint(x: 493, y: 153), CGPoint(x: 590, y: 153), CGPoint(x: 661, y: 150)])
        try press("文字", in: selector)
        try drag(canvas, [CGPoint(x: 593, y: 332), CGPoint(x: 593, y: 332)])
        let editor = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextView }.first)
        editor.insertText("确认这里", replacementRange: editor.selectedRange())
        try evidence(selector, name: "annotations.png")
        let count = board.changeCount
        try press("复制", in: selector)
        XCTAssertGreaterThan(board.changeCount, count)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(canvas.marks.last?.text, "确认这里")
        let originalPNG = try XCTUnwrap(board.data(forType: .png))
        let png = try XCTUnwrap(NSBitmapImageRep(data: originalPNG))
        let tiff = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(board.data(forType: .tiff))))
        XCTAssertEqual(png.pixelsWide, 1908); XCTAssertEqual(png.pixelsHigh, 984)
        XCTAssertEqual(png.pixelsWide, tiff.pixelsWide); XCTAssertEqual(png.pixelsHigh, tiff.pixelsHigh)
        let receiver = NSTextView()
        receiver.isRichText = true; receiver.importsGraphics = true
        XCTAssertTrue(receiver.readSelection(from: board))
        XCTAssertNotNil(receiver.attributedString().attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
        let color = try XCTUnwrap(png.colorAt(x: 162, y: 284)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.redComponent - color.greenComponent, 0.55)
        let corner = try XCTUnwrap(png.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
        XCTAssertEqual(corner.redComponent, corner.greenComponent, accuracy: 0.02)
        if let path = ProcessInfo.processInfo.environment["SHOUBIAN_CAPTURE_PREVIEWS"] {
            try originalPNG.write(to: URL(fileURLWithPath: path).appendingPathComponent("pasted.png"))
        }
        try await checkHistory(clips, board: board, png: originalPNG)
    }

    private func checkHistory(_ clips: ClipboardController, board: NSPasteboard, png: Data) async throws {
        board.clearContents(); board.setString("接下来的一次复制", forType: .string)
        for _ in 0..<150 where clips.history.first(where: \.isImage) == nil { try await Task.sleep(for: .milliseconds(15)) }
        let item = try XCTUnwrap(clips.history.first(where: \.isImage))
        XCTAssertNotNil(item.thumbnail.flatMap(NSImage.init(data:)))
        XCTAssertTrue(item.matches("1908 × 984"))
        let success = await clips.copyToClipboard(item)
        XCTAssertTrue(success)
        XCTAssertEqual(board.data(forType: .png), png)
        XCTAssertNotNil(board.data(forType: .tiff))
        clips.poll()
        XCTAssertEqual(clips.history.filter(\.isImage).count, 1)
    }

    func testPlainScreenshotCopiesWithHistoryOffAndWatcherRespectsProtectedImageTypes() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = NSPasteboard.withUniqueName()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = folder.appendingPathComponent("clips.sqlite")
        let suite = "shoubian.image-rules." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            board.releaseGlobally(); defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let clips = ClipboardController(defaults: defaults, pasteboard: board, database: db)
        let capture = CaptureController(pasteboard: board)
        defer { clips.shutdown(); capture.shutdown() }
        capture.didCopyImage = { clips.poll() }
        let panel = capture.showSelector(on: screen, frame: CGRect(origin: screen.frame.origin, size: size), image: try paper(), direct: false)
        let selector = try XCTUnwrap(panel.contentView as? RegionSelector)
        try drag(selector, [crop.origin, CGPoint(x: crop.maxX, y: crop.maxY)])
        try press("复制", in: selector)
        let tiff = try XCTUnwrap(board.data(forType: .tiff))
        XCTAssertEqual(try XCTUnwrap(NSBitmapImageRep(data: tiff)).pixelsWide, 1908)
        XCTAssertFalse(FileManager.default.fileExists(atPath: db.path))
        clips.setPreference(true, key: ClipPref.history)
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        board.clearContents(); board.declareTypes([.tiff, concealed], owner: nil); board.setData(tiff, forType: .tiff)
        clips.poll()
        clips.setPreference(true, key: ClipPref.paused)
        board.clearContents(); board.setData(tiff, forType: .tiff); clips.poll()
        clips.setPreference(false, key: ClipPref.paused)
        clips.poll()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(FileManager.default.fileExists(atPath: db.path))
        board.clearContents(); board.setData(tiff, forType: .tiff); clips.poll()
        for _ in 0..<150 where clips.history.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(clips.history.filter(\.isImage).count, 1)
    }

    func testOneClickRedactionAndRecroppingKeepMarksOverTheirSource() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let capture = CaptureController()
        defer { capture.shutdown() }
        let panel = capture.showSelector(on: screen, frame: CGRect(origin: screen.frame.origin, size: size), image: try paper(), direct: false)
        let selector = try XCTUnwrap(panel.contentView as? RegionSelector)
        try drag(selector, [crop.origin, CGPoint(x: crop.maxX, y: crop.maxY)])
        try press("马赛克", in: selector)
        let canvas = try XCTUnwrap(selector.canvas)
        try press("一键打码", in: selector)
        for _ in 0..<150 where canvas.marks.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        let region = try XCTUnwrap(canvas.marks.first)
        XCTAssertTrue(region.rect.contains(CGPoint(x: 600 - crop.minX, y: 277 - crop.minY)))
        XCTAssertFalse(region.rect.contains(CGPoint(x: 370 - crop.minX, y: 326 - crop.minY)))
        try press("撤销", in: selector)
        XCTAssertTrue(canvas.marks.isEmpty)
        try press("重做", in: selector)
        try press("选择", in: selector)
        let from = CGPoint(x: crop.minX, y: crop.midY), to = CGPoint(x: crop.minX + 40, y: crop.midY)
        XCTAssertTrue(selector.hitTest(from) === selector)
        try drag(selector, [from, to])
        XCTAssertEqual(canvas.frame.minX, to.x)
        XCTAssertEqual(canvas.marks.first?.rect.minX, region.rect.minX - 40)
        XCTAssertEqual(try XCTUnwrap(selector.finalImage()).width, Int(crop.width - 40) * 2)
        try press("撤销", in: selector)
        try press("重做", in: selector)
        XCTAssertEqual(canvas.marks.first?.rect.minX, region.rect.minX - 40)
    }

    func testSavedSelectionShowsTheActualFilenameWithoutTakingKeyboardFocus() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let capture = CaptureController()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { capture.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let image = try paper()
        let file = directory.appendingPathComponent("纸样.png")
        try Data("原稿".utf8).write(to: file)
        let saved = try await CapturePNG.write(image, to: file, automaticStem: "纸样")
        let panel = capture.showSelector(on: screen, frame: screen.visibleFrame, image: image, direct: false)
        let selector = try XCTUnwrap(panel.contentView as? RegionSelector)
        try XCTUnwrap(selector.onSaved)(saved)
        let receipt = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title == "截图已保存" })
        XCTAssertEqual(receipt.accessibilityHelp(), "纸样_2.png")
        XCTAssertFalse(receipt.isKeyWindow)
        XCTAssertFalse(receipt.ignoresMouseEvents)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(try Data(contentsOf: file), Data("原稿".utf8))
    }

    func testIdenticalSaveTimeAndConcurrentWritersPreserveAllFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stem = CapturePNG.datedStem(at: Date(timeIntervalSince1970: 0), timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600)))
        XCTAssertEqual(stem, "Puar 截图_1970-01-01_08-00-00")
        let first = directory.appendingPathComponent(CapturePNG.suggestedName(stem: stem, in: directory))
        let panel = NSSavePanel()
        panel.directoryURL = directory
        let naming = CaptureSaveName(panel: panel)
        let initialName = panel.nameFieldStringValue
        try Data().write(to: directory.appendingPathComponent(initialName))
        naming.panel(panel, didChangeToDirectoryURL: directory)
        XCTAssertNotEqual(panel.nameFieldStringValue, initialName)
        XCTAssertNotNil(naming.automaticStem(for: directory.appendingPathComponent(panel.nameFieldStringValue)))
        panel.nameFieldStringValue = "会议截图.png"
        naming.panel(panel, didChangeToDirectoryURL: directory)
        XCTAssertEqual(panel.nameFieldStringValue, "会议截图.png")
        XCTAssertNil(naming.automaticStem(for: directory.appendingPathComponent("会议截图.png")))
        try FileManager.default.removeItem(at: directory.appendingPathComponent(initialName))
        let existing = Data("旧文件".utf8)
        try existing.write(to: first)
        let next = directory.appendingPathComponent(CapturePNG.suggestedName(stem: stem, in: directory))
        XCTAssertEqual(next.lastPathComponent, stem + "_2.png")
        let image = try paper()
        async let a = CapturePNG.write(image, to: next, automaticStem: stem)
        async let b = CapturePNG.write(image, to: next, automaticStem: stem)
        let urls = try await [a, b]
        XCTAssertEqual(Set(urls.map(\.lastPathComponent)), [stem + "_2.png", stem + "_3.png"])
        XCTAssertEqual(try Data(contentsOf: first), existing)
        for url in urls { XCTAssertEqual(try NSBitmapImageRep(data: Data(contentsOf: url))?.pixelsWide, image.width) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 3)
    }

    func testImageStorageMigratesTextAndSnippetsAndPrunesOriginals() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("clips.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let now = Date(), snippet = UUID(), text = UUID()
        let sql = """
            CREATE TABLE clips(id TEXT PRIMARY KEY,kind TEXT NOT NULL,text TEXT NOT NULL,source TEXT NOT NULL,date REAL NOT NULL,name TEXT NOT NULL,category TEXT NOT NULL);
            INSERT INTO clips VALUES('\(text.uuidString)','history','旧文字','测试',\(now.timeIntervalSince1970),'','');
            INSERT INTO clips VALUES('\(snippet.uuidString)','snippet','已有片段','',0,'常用语','常用');
            PRAGMA user_version=1;
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let repo = ClipRepository(url: url)
        let source = try paper()
        let tiff = try XCTUnwrap(NSBitmapImageRep(cgImage: source).tiffRepresentation)
        let image = try XCTUnwrap(ClipImage(data: tiff))
        try repo.record(image, source: "预览", now: now, days: 7, limit: 5)
        let item = try XCTUnwrap(repo.items(snippets: false).first(where: \.isImage))
        try repo.record(image, source: "Puar", now: now.addingTimeInterval(1), days: 7, limit: 5)
        let reopened = ClipRepository(url: url)
        XCTAssertEqual(try reopened.items(snippets: false).map(\.id), [item.id, text])
        XCTAssertEqual(try reopened.items(snippets: true).map(\.id), [snippet])
        XCTAssertEqual(try reopened.imageData(for: item.id), image.png)
        try reopened.prune(days: 1, limit: 5, now: now.addingTimeInterval(172800))
        XCTAssertThrowsError(try reopened.imageData(for: item.id))
        XCTAssertEqual(try reopened.items(snippets: true).first?.text, "已有片段")
    }

    func testClipRepositoryMigratesInlinePNGToSeparatedImageTable() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("legacy-v3.sqlite")
        let source = try paper()
        let tiff = try XCTUnwrap(NSBitmapImageRep(cgImage: source).tiffRepresentation)
        let clipImage = try XCTUnwrap(ClipImage(data: tiff))
        let imageID = UUID()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let schema = """
            CREATE TABLE clips(id TEXT PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, source TEXT NOT NULL, date REAL NOT NULL, name TEXT NOT NULL, category TEXT NOT NULL, png BLOB, thumbnail BLOB, imageHash TEXT);
            CREATE INDEX clips_kind_date ON clips(kind, date DESC);
            CREATE TABLE snippet_groups(id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL UNIQUE, position INTEGER NOT NULL, enabled INTEGER NOT NULL);
            CREATE TABLE snippet_group_aliases(id TEXT PRIMARY KEY NOT NULL, groupID TEXT NOT NULL REFERENCES snippet_groups(id) ON DELETE CASCADE);
            ALTER TABLE clips ADD COLUMN snippetGroup TEXT REFERENCES snippet_groups(id);
            ALTER TABLE clips ADD COLUMN snippetPosition INTEGER NOT NULL DEFAULT 0;
            ALTER TABLE clips ADD COLUMN snippetEnabled INTEGER NOT NULL DEFAULT 1;
            CREATE INDEX clips_snippet_order ON clips(snippetGroup,snippetPosition) WHERE kind='snippet';
            PRAGMA user_version = 3;
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "INSERT INTO clips(id,kind,text,source,date,name,category,imageHash,png,thumbnail) VALUES(?,'history','','预览',?,'图片','','hash',?,?)", -1, &stmt, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_bind_text(stmt, 1, imageID.uuidString, -1, transient), SQLITE_OK)
        XCTAssertEqual(sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970), SQLITE_OK)
        clipImage.png.withUnsafeBytes { _ = sqlite3_bind_blob(stmt, 3, $0.baseAddress, Int32(clipImage.png.count), transient) }
        clipImage.thumbnail.withUnsafeBytes { _ = sqlite3_bind_blob(stmt, 4, $0.baseAddress, Int32(clipImage.thumbnail.count), transient) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
        sqlite3_finalize(stmt)
        sqlite3_close(db)

        let repo = ClipRepository(url: url)
        XCTAssertEqual(try repo.imageData(for: imageID), clipImage.png)
        // 验证主表 png 已迁移清空且 user_version 已升级到 4。
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var versionStmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &versionStmt, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(versionStmt), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(versionStmt, 0), 4)
        sqlite3_finalize(versionStmt)

        var checkStmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT png IS NULL FROM clips WHERE id='\(imageID.uuidString)'", -1, &checkStmt, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(checkStmt), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(checkStmt, 0), 1)
        sqlite3_finalize(checkStmt)

        // 验证删除记录后 clip_images 会级联/清理移除对应原图。
        try repo.deleteHistory(imageID)
        var countStmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM clip_images", -1, &countStmt, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(countStmt), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(countStmt, 0), 0)
        sqlite3_finalize(countStmt)
    }
}
