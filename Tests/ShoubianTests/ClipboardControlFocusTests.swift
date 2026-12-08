import AppKit
import XCTest
@testable import Shoubian

final class ClipboardControlFocusTests: XCTestCase {
    @MainActor func testCopyUsesTheHighlightedRecordAndLeavesNativeTextSelectionAlone() async throws {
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
        let text = "  校样🖋️\r\n\t第二行，保留缩进。\n"
        let storage = ClipRepository(url: database)
        let start = Date()
        try storage.record("另一条记录", source: "", now: start, days: 7, limit: 20)
        try storage.record(text, source: "", now: start.addingTimeInterval(1), days: 7, limit: 20)
        defaults.set(true, forKey: ClipPref.paste)
        let owner = ClipboardController(defaults: defaults, pasteboard: board, database: database)
        defer { owner.shutdown() }
        owner.refresh()
        let deadline = ContinuousClock.now + .seconds(3)
        while owner.history.count != 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(owner.history.count, 2)

        let popup = ClipPopup(owner: owner)
        let window = popup.window
        let content = try XCTUnwrap(window.contentView)
        window.setContentSize(NSSize(width: 382, height: 224))
        popup.reload()
        content.layoutSubtreeIfNeeded()
        func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            if let match = view as? T { return match }
            return view.subviews.lazy.compactMap { descendant(type, in: $0) }.first
        }
        let table = try XCTUnwrap(descendant(NSTableView.self, in: content))
        let search = try XCTUnwrap(descendant(NSSearchField.self, in: content))
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "c",
            charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
        XCTAssertTrue(window.makeFirstResponder(table))
        XCTAssertTrue(popup.handle(key))
        XCTAssertEqual(board.string(forType: .string), text)

        let point = table.convert(NSPoint(x: 10, y: table.rect(ofRow: 0).midY), to: nil)
        let rightClick = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(table.menu(for: rightClick))
        let copy = try XCTUnwrap(menu.item(withTitle: "复制原文"))
        XCTAssertEqual(copy.keyEquivalent, "c")
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        board.clearContents()
        menu.performActionForItem(at: menu.index(of: copy))
        XCTAssertEqual(board.string(forType: .string), text)

        board.clearContents()
        board.setString("原剪贴板", forType: .string)
        let find = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "f",
            charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
        XCTAssertTrue(popup.handle(find))
        let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        editor.insertText("3435", replacementRange: NSRange(location: NSNotFound, length: 0))
        let searchContent = try XCTUnwrap(search.superview)
        let lens = try XCTUnwrap(searchContent.subviews.compactMap { $0 as? NSImageView }.first)
        let editorFrame = editor.convert(editor.bounds, to: searchContent)
        XCTAssertGreaterThanOrEqual(editorFrame.minX, lens.frame.maxX + 3)
        XCTAssertNil((search.cell as? NSSearchFieldCell)?.searchButtonCell)
        XCTAssertFalse(popup.handle(key))
        XCTAssertEqual(board.string(forType: .string), "原剪贴板")
    }

    @MainActor func testSpaceOnFocusedOptionsButtonIsDeliveredToThatButton() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaultsID = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsID))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); defaults.removePersistentDomain(forName: defaultsID); try? FileManager.default.removeItem(at: root) }
        let owner = ClipboardController(defaults: defaults, pasteboard: board, database: root.appendingPathComponent("clips.sqlite"))
        defer { owner.shutdown() }
        let panel = ClipPopup(owner: owner)
        func options(in view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.accessibilityLabel() == "剪贴板选项" { return button }
            return view.subviews.lazy.compactMap(options).first
        }
        let button = try XCTUnwrap(options(in: XCTUnwrap(panel.window.contentView)))
        XCTAssertTrue(panel.window.makeFirstResponder(button))
        XCTAssertTrue(panel.window.firstResponder === button)
        let space = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        XCTAssertFalse(panel.handle(space), "焦点在选项按钮时，空格应由原生按钮处理")
        XCTAssertTrue(panel.window.firstResponder === button)
    }
}
