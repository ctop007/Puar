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
        let optionUp = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: false, keyCode: 126))
        XCTAssertFalse(popup.handle(optionUp))
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53))
        XCTAssertTrue(popup.handle(escape))
        XCTAssertEqual(search.stringValue, "")
        XCTAssertTrue(window.firstResponder === table)
        XCTAssertEqual(table.numberOfRows, 2)

        // 右键菜单打开后，搜索或刷新改变了选中行，操作仍应针对最初点中的原文。
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let favorite = try XCTUnwrap(menu.item(withTitle: "收藏为片段"))
        menu.performActionForItem(at: menu.index(of: favorite))
        let saved = ContinuousClock.now + .seconds(3)
        while owner.snippets.isEmpty, ContinuousClock.now < saved { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(owner.snippets.map(\.text), [text])
    }

    @MainActor func testFreshRowsFollowNewestUntilManualSelectionAndGroupsSkipHiddenEntries() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = root.appendingPathComponent("clips.sqlite")
        let domain = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: root)
        }
        let storage = ClipRepository(url: db)
        try storage.saveSnippet(text: "一", name: "", group: "常用")
        let hidden = try storage.createSnippetGroup("隐藏")
        try storage.setSnippetEnabled(false, id: hidden, group: true)
        try storage.saveSnippet(text: "二", name: "", group: "很长的分组名称，用来验证面板的空间有限")
        try storage.saveSnippet(text: "三", name: "", group: "很长的分组名称，用来验证面板的空间有限")
        let owner = ClipboardController(defaults: defaults, pasteboard: board, database: db)
        defer { owner.shutdown() }
        let panel = ClipPopup(owner: owner)
        let window = panel.window
        let content = try XCTUnwrap(window.contentView)
        window.setContentSize(NSSize(width: 320, height: 240))
        @MainActor func tableIn(_ view: NSView) -> NSTableView? {
            (view as? NSTableView) ?? view.subviews.lazy.compactMap(tableIn).first
        }
        let table = try XCTUnwrap(tableIn(content))
        let base = Date()
        @MainActor func add(_ index: Int) async throws {
            try storage.record("记录 \(index)", source: "", now: base.addingTimeInterval(Double(index)), days: 7, limit: 20)
            owner.refresh()
            let deadline = ContinuousClock.now + .seconds(3)
            while owner.history.count != index, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            panel.reload()
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(table.numberOfRows, index)
        }
        try await add(1)
        try await add(2)
        XCTAssertEqual(table.selectedRow, 0)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        try await add(3)
        XCTAssertEqual(table.selectedRow, 2)
        @MainActor func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            XCTAssertTrue(panel.handle(event))
            content.layoutSubtreeIfNeeded()
        }
        try press("\t", 48, .control)
        XCTAssertEqual(table.numberOfRows, 3)
        try press("]", 30, .command)
        XCTAssertEqual(table.numberOfRows, 1)
        try press("]", 30, .command)
        XCTAssertEqual(table.numberOfRows, 2)
        owner.setPreference(ClipSnippetFilterStyle.sideIcons.rawValue, key: ClipPref.snippetFilterStyle)
        panel.reload()
        try press("[", 33, .command)
        XCTAssertEqual(table.numberOfRows, 1)
        try press("[", 33, .command)
        XCTAssertEqual(table.numberOfRows, 3)
    }

    @MainActor func testCaretSizeResetDoesNotChangeClipboardPrivacyOrPresentation() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let domain = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: root)
        }
        defaults.set(Double.nan, forKey: ClipPref.caretWidth)
        defaults.set(Double.infinity, forKey: ClipPref.caretMaxHeight)
        defaults.set(8, forKey: ClipPref.caretVisibleCount)
        defaults.set(true, forKey: ClipPref.paused)
        defaults.set(true, forKey: ClipPref.paste)
        defaults.set(ClipPresentation.shelf.rawValue, forKey: ClipPref.presentation)
        defaults.set("com.example.private", forKey: ClipPref.excluded)
        let owner = ClipboardController(defaults: defaults, pasteboard: board, database: root.appendingPathComponent("clips.sqlite"))
        defer { owner.shutdown() }
        XCTAssertEqual(owner.caretWidth, ClipPref.defaultCaretWidth)
        XCTAssertEqual(owner.caretMaxHeight, ClipPref.defaultCaretMaxHeight)
        XCTAssertTrue(owner.hasCustomCaretSize)
        owner.resetCaretSize()
        XCTAssertFalse(owner.hasCustomCaretSize)
        XCTAssertTrue(owner.paused)
        XCTAssertTrue(owner.directPaste)
        XCTAssertFalse(owner.historyEnabled)
        XCTAssertEqual(owner.presentation, .shelf)
        XCTAssertEqual(owner.customExclusions, ["com.example.private"])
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
