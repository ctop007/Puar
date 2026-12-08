import AppKit
import XCTest
@testable import Shoubian

final class ClipboardEmptyStateTests: XCTestCase {
    @MainActor
    func testReturnOpensSavedSnippetsFromEmptyHistoryAndCannotCopyHiddenRowOnError() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let database = directory.appendingPathComponent("clips.sqlite")
        let defaultsID = "shoubian.clip.empty." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsID))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: defaultsID)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set(true, forKey: ClipPref.history)
        defaults.set(true, forKey: ClipPref.paused)
        let repo = ClipRepository(url: database)
        try repo.saveSnippet(text: "收藏的文字", name: "签名", group: "常用")
        let owner = ClipboardController(defaults: defaults, pasteboard: board, database: database)
        defer { owner.shutdown() }
        owner.refresh()
        let deadline = Date().addingTimeInterval(3)
        while owner.snippets.isEmpty && Date() < deadline { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(owner.snippets.count, 1)
        let popup = ClipPopup(owner: owner)
        popup.reload()
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36))
        board.setString("原剪贴板", forType: .string)
        XCTAssertTrue(popup.handle(key))
        XCTAssertEqual(board.string(forType: .string), "原剪贴板")
        XCTAssertTrue(popup.handle(key))
        XCTAssertEqual(board.string(forType: .string), "收藏的文字")
        board.setString("保留这段", forType: .string)
        owner.status = "无法读取记录"
        popup.reload()
        XCTAssertTrue(popup.handle(key))
        XCTAssertEqual(board.string(forType: .string), "保留这段")
    }
}
