import AppKit
import XCTest
@testable import Shoubian

final class ClipboardRowAppearanceTests: XCTestCase {
    @MainActor
    func testColdPopupShowsStoredRowsAndNewTextAndImageFromPasteboard() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let database = folder.appendingPathComponent("clips.sqlite")
        let domain = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = ClipRepository(url: database)
        for index in 1...42 {
            try store.record("已保存的文字 \(index)", source: "测试", now: Date(), days: 7, limit: 200)
        }
        defaults.set(true, forKey: ClipPref.history)
        let controller = ClipboardController(defaults: defaults, pasteboard: board, database: database)
        defer { controller.shutdown() }
        let screen = try XCTUnwrap(ClipScreen.connected.first)
        let pointer = CGPoint(x: screen.visible.midX, y: screen.visible.midY)
        let anchor = try XCTUnwrap(ClipAnchor.resolve(caret: nil, selectionLength: nil, pointer: pointer, screens: [screen]))
        let trigger = ClipInvocation(app: nil, element: nil, range: nil, anchor: anchor, canTargetPaste: false)
        controller.show(invocation: trigger)

        func waitForRows(_ expected: Int) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while controller.history.count != expected && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(controller.history.count, expected)
        }
        func descendants(_ view: NSView) -> [NSView] {
            view.subviews.flatMap { [$0] + descendants($0) }
        }
        func visibleRows() throws -> [ClipCell] {
            let window = try XCTUnwrap(NSApp.windows.first { $0.title == "快捷剪贴板" && $0.isVisible })
            let surface = try XCTUnwrap(window.contentView)
            surface.layoutSubtreeIfNeeded()
            let table = try XCTUnwrap(descendants(surface).compactMap { $0 as? NSTableView }.first)
            let scroll = try XCTUnwrap(table.enclosingScrollView)
            XCTAssertGreaterThanOrEqual(scroll.contentSize.height, 5 * table.rowHeight)
            XCTAssertGreaterThan(table.tableColumns[0].width, 200)
            let range = table.rows(in: table.visibleRect)
            return (range.location..<NSMaxRange(range)).compactMap {
                table.view(atColumn: 0, row: $0, makeIfNecessary: false) as? ClipCell
            }
        }
        try await waitForRows(42)
        XCTAssertGreaterThanOrEqual(try visibleRows().count, 5)
        board.clearContents()
        board.setString("刚复制的文字", forType: .string)
        controller.poll()
        try await waitForRows(43)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 12, pixelsHigh: 8,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        board.clearContents()
        board.setData(png, forType: .png)
        controller.poll()
        try await waitForRows(44)
        controller.dismiss(returnFocus: false)
        controller.show(invocation: trigger)
        let cells = try visibleRows()
        XCTAssertTrue(cells.contains { $0.accessibilityLabel()?.contains("刚复制的文字") == true })
        let picture = try XCTUnwrap(cells.first { $0.accessibilityLabel()?.contains("图片") == true })
        XCTAssertNotNil(descendants(picture).compactMap { $0 as? NSImageView }.first?.image)
    }

    @MainActor
    func testSelectedRecordStaysLegibleInBothAppearancesAndAtNarrowWidths() async throws {
        let item = ClipItem(id: UUID(), text: String(repeating: "较长的标题", count: 12) + "\n交付检查",
                            source: "测试邮件", date: Date(), name: "", group: "")
        let cell = ClipCell(frame: NSRect(x: 0, y: 0, width: 382, height: 41))
        cell.configure(item, snippets: false)
        cell.showSelection(true)
        let fields = cell.subviews.compactMap { $0 as? NSTextField }
        let title = try XCTUnwrap(fields.first { $0.stringValue == item.title })
        let preview = try XCTUnwrap(fields.first { $0.stringValue == item.preview })
        let source = try XCTUnwrap(fields.first { $0.stringValue.contains(item.source) })
        for width in [382, 292] {
            cell.setFrameSize(NSSize(width: width, height: 41))
            cell.layoutSubtreeIfNeeded()
            XCTAssertLessThan(title.frame.width, title.intrinsicContentSize.width)
            XCTAssertGreaterThanOrEqual(source.frame.width, source.intrinsicContentSize.width - 1)
            XCTAssertLessThan(title.frame.maxX, source.frame.minX)
            XCTAssertLessThan(preview.frame.maxX, cell.more.frame.minX)
        }

        let row = ClipRow(frame: cell.bounds)
        row.isSelected = true
        var fills: [CGFloat] = []
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            row.appearance = appearance
            cell.appearance = appearance
            // Sample the production selection drawing between glyphs, independent of the screen scale.
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                pixelsWide: Int(row.bounds.width), pixelsHigh: Int(row.bounds.height), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            appearance.performAsCurrentDrawingAppearance { row.drawSelection(in: row.bounds) }
            NSGraphicsContext.restoreGraphicsState()
            let background = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
            XCTAssertGreaterThan(background.alphaComponent, 0.99)
            let fill = try luminance(background, in: appearance)
            fills.append(fill)
            for field in [title, preview, source] {
                let ink = try luminance(XCTUnwrap(field.textColor), in: appearance)
                XCTAssertGreaterThanOrEqual((max(fill, ink) + 0.05) / (min(fill, ink) + 0.05), 4.5)
            }
        }
        XCTAssertGreaterThan(fills[0], fills[1] + 0.3, "亮色外观须保留浅色选中底")
    }

    private func luminance(_ color: NSColor, in appearance: NSAppearance) throws -> CGFloat {
        var rgb: NSColor?
        appearance.performAsCurrentDrawingAppearance { rgb = color.usingColorSpace(.sRGB) }
        let sample = try XCTUnwrap(rgb)
        func linear(_ v: CGFloat) -> CGFloat {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(sample.redComponent) + 0.7152 * linear(sample.greenComponent) + 0.0722 * linear(sample.blueComponent)
    }
}
