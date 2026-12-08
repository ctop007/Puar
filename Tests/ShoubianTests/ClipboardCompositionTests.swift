import AppKit
import Carbon
import XCTest
@testable import Shoubian

final class ClipboardCompositionTests: XCTestCase {
    @MainActor
    func testMarkedSearchKeepsTheEditorAndCommitOnlyFiltersResults() async throws {
        _ = NSApplication.shared
        let id = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let database = directory.appendingPathComponent("clips.sqlite")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: directory)
        }
        let texts = ["fa one", "fa two", "发布 周报", "发布周报"]
        let repo = ClipRepository(url: database)
        for text in texts {
            try repo.record(text, source: "测试", now: Date(), days: 7, limit: 20)
        }
        let owner = ClipboardController(defaults: defaults, pasteboard: board, database: database)
        defer { owner.shutdown() }
        owner.refresh()
        let deadline = Date().addingTimeInterval(3)
        while owner.history.count != texts.count && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(owner.history.count, texts.count)
        let popup = ClipPopup(owner: owner)
        let screen = try XCTUnwrap(ClipScreen.connected.first)
        let anchor = ClipAnchor(rect: CGRect(x: screen.visible.midX, y: screen.visible.midY, width: 1, height: 16),
                                screen: screen, atCaret: true)
        popup.present(at: anchor)
        defer { popup.endSession() }
        let window = popup.window
        let content = try XCTUnwrap(window.contentView)
        let search = try XCTUnwrap(descendant(NSSearchField.self, in: content))
        let table = try XCTUnwrap(descendant(NSTableView.self, in: content))
        XCTAssertTrue(window.makeFirstResponder(search))
        let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        XCTAssertTrue(window.firstResponder === editor)

        let noReplacement = NSRange(location: NSNotFound, length: 0)
        editor.setMarkedText("fa", selectedRange: NSRange(location: 2, length: 0), replacementRange: noReplacement)
        XCTAssertTrue(editor.hasMarkedText())
        let selection = table.selectedRowIndexes
        let originalBoard = board.changeCount
        // AppKit calls the input context after the local key monitor returns an unconsumed event.
        let compositionKeys = [(kVK_UpArrow, "\u{F700}"), (kVK_DownArrow, "\u{F701}"),
                               (kVK_LeftArrow, "\u{F702}"), (kVK_RightArrow, "\u{F703}"),
                               (kVK_Space, " "), (kVK_Return, "\r"), (kVK_Escape, "\u{1B}")]
        for (code, characters) in compositionKeys {
            XCTAssertFalse(try popup.handle(key(code, characters)), "组词中不应拦截键码 \(code)")
            XCTAssertTrue(window.firstResponder === editor)
            XCTAssertTrue(editor.hasMarkedText())
            XCTAssertEqual(table.selectedRowIndexes, selection)
            XCTAssertEqual(board.changeCount, originalBoard)
        }

        // Drive the NSTextInputClient callbacks directly so the user's input source stays untouched.
        editor.insertText("发布", replacementRange: editor.markedRange())
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(search.stringValue, "发布")
        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertFalse(try popup.handle(key(kVK_Space, " ")))
        editor.insertText(" ", replacementRange: noReplacement)
        editor.insertText("周报", replacementRange: noReplacement)
        XCTAssertEqual(search.stringValue, "发布 周报")
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertEqual(board.changeCount, originalBoard)

        XCTAssertTrue(try popup.handle(key(kVK_DownArrow, "\u{F701}")))
        XCTAssertTrue(window.firstResponder === table)
        XCTAssertTrue(try popup.handle(key(kVK_Space, " ")))
        let child = try XCTUnwrap(window.childWindows?.first as? ClipPreviewPanel)
        let preview = try XCTUnwrap(child.firstResponder as? NSTextView)
        XCTAssertEqual(preview.string, "发布 周报")
        XCTAssertEqual(board.changeCount, originalBoard)

        XCTAssertTrue(try popup.handle(key(kVK_Escape, "\u{1B}")))
        XCTAssertTrue(window.makeFirstResponder(search))
        let queryEditor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        queryEditor.insertText("无人匹配的合成检索", replacementRange: NSRange(location: 0, length: queryEditor.string.utf16.count))
        XCTAssertEqual(table.numberOfRows, 0)
        XCTAssertTrue(try popup.handle(key(kVK_Return, "\r")))
        XCTAssertEqual(search.stringValue, "")
        XCTAssertEqual(table.numberOfRows, texts.count)
        XCTAssertEqual(board.changeCount, originalBoard)
    }

    @MainActor
    private func key(_ code: Int, _ characters: String) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code)))
    }

    @MainActor
    private func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = descendant(type, in: child) { return match }
        }
        return nil
    }
}
