import AppKit
import Carbon
import SwiftUI
import XCTest
@testable import Shoubian

final class WorkspaceFeatureTests: XCTestCase {
    @MainActor func testCommandSearchOrdersExactMatchesAndKeepsDisabledModulesDiscoverable() throws {
        let app = AppDelegate()
        defer { app.shortcuts.shutdown() }
        XCTAssertEqual(WorkspaceCommand.results(for: "翻译", in: app).first, .page(.translation))
        XCTAssertEqual(WorkspaceCommand.results(for: "剪贴板翻译", in: app).first, .tool(.translate))
        XCTAssertEqual(WorkspaceCommand.results(for: "识别文字", in: app).first, .tool(.regionOCR))
        XCTAssertEqual(WorkspaceCommand.results(for: " OCR  文字 ", in: app).first, .tool(.regionOCR))
        XCTAssertEqual(WorkspaceCommand.results(for: "新建笔记", in: app).first, .create(.note))
        XCTAssertEqual(WorkspaceCommand.results(for: "添加待办", in: app).first, .create(.todo))
        XCTAssertTrue(WorkspaceCommand.results(for: "unmatched fixture", in: app).isEmpty)

        app.disabled = [ToolAction.translate.module, ToolAction.todo.module]
        let disabled = WorkspaceCommand.results(for: "翻译", in: app)
        XCTAssertEqual(disabled.first, .page(.translation))
        XCTAssertFalse(disabled.contains(.tool(.regionTranslation)))
        XCTAssertFalse(disabled.contains(.tool(.translate)))
        XCTAssertTrue(WorkspaceCommand.results(for: "添加待办", in: app).isEmpty)
        XCTAssertNil(app.existingRelay)
    }

    @MainActor func testCommandPaletteUsesSavedOCRKeyAndStartsTheChosenOrganizerDraft() throws {
        let suite = "WorkspaceCommandTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let chord = KeyChord(code: UInt32(kVK_ANSI_O), modifiers: UInt32(controlKey | cmdKey), label: "O")
        defaults.set(try JSONEncoder().encode(chord), forKey: "key.regionOCR")
        let keys = Shortcuts(defaults: defaults)
        defer { keys.shutdown() }
        XCTAssertEqual(WorkspaceCommand.tool(.regionOCR).shortcut(in: keys), chord.display)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let desk = OrganizerController(database: directory.appendingPathComponent("organizer.sqlite"))
        let app = AppDelegate(organizer: desk)
        defer { app.shortcuts.shutdown() }
        WorkspaceCommand.create(.note).perform(in: app)
        XCTAssertEqual(app.workspacePage, .organizer)
        XCTAssertEqual(desk.section, "笔记")
        XCTAssertEqual(desk.pendingEdit?.kind, .note)
        desk.pendingEdit = nil
        WorkspaceCommand.create(.todo).perform(in: app)
        XCTAssertEqual(desk.section, "待办")
        XCTAssertEqual(desk.pendingEdit?.kind, .todo)
        desk.pendingEdit = nil
        app.disabled.insert(ToolAction.todo.module)
        WorkspaceCommand.create(.note).perform(in: app)
        XCTAssertNil(desk.pendingEdit)
    }

    @MainActor func testPaletteFieldNavigatesFilteredCommandsAndLeavesMarkedTextToTheInputMethod() async throws {
        _ = NSApplication.shared
        let app = AppDelegate()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close(); app.shortcuts.shutdown() }
        var submitted: [WorkspaceCommand] = []
        var closed = false
        let host = NSHostingView(rootView: WorkspaceCommandPalette(app: app, keys: app.shortcuts,
            dismiss: { closed = true }, execute: { submitted.append($0) }))
        window.contentView = host

        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        func findField(_ parent: NSView) -> NSTextField? {
            if let field = parent as? NSTextField, field.accessibilityIdentifier() == "workspace.commandPalette.search" { return field }
            for child in parent.subviews {
                if let field = findField(child) { return field }
            }
            return nil
        }
        try await settle()
        let field = try XCTUnwrap(findField(host))
        let delegate = try XCTUnwrap(field.delegate)
        let editor = NSTextView()
        func type(_ query: String) async throws {
            field.stringValue = query
            delegate.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
            try await settle()
        }
        func key(_ command: Selector) -> Bool {
            delegate.control?(field, textView: editor, doCommandBy: command) == true
        }

        try await type("翻译")
        let matches = WorkspaceCommand.results(for: "翻译", in: app)
        XCTAssertTrue(key(#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(submitted.last, .page(.translation))
        XCTAssertTrue(key(#selector(NSResponder.moveDown(_:))))
        try await settle()
        XCTAssertTrue(key(#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(submitted, Array(matches.prefix(2)))
        try await type("无此测试命令")
        XCTAssertTrue(key(#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(submitted.count, 2)
        editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(key(#selector(NSResponder.cancelOperation(_:))))
        XCTAssertFalse(closed)
        editor.unmarkText()
        XCTAssertTrue(key(#selector(NSResponder.cancelOperation(_:))))
        XCTAssertTrue(closed)
        XCTAssertFalse(window.isVisible)
    }

    @MainActor func testWorkspaceCopiesStoredTextAndSavesSnippetWithoutQuickPopupOrHistoryCapture() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("clipboard.sqlite")
        let repo = ClipRepository(url: file)
        try repo.record("核对展示位置", source: "测试工具", now: .now, days: 7, limit: 10)
        let suite = "WorkspaceClipboardTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clips = ClipboardController(defaults: defaults, pasteboard: board, database: file)
        defer { clips.shutdown() }

        clips.refresh()
        let deadline = ContinuousClock.now + .seconds(2)
        while clips.history.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let stored = try XCTUnwrap(clips.rows(snippets: false, query: "位置").first)
        let copied = await clips.copyToClipboard(stored)
        XCTAssertTrue(copied)
        XCTAssertEqual(board.string(forType: .string), stored.text)
        XCTAssertFalse(clips.historyEnabled)
        XCTAssertFalse(clips.canOfferPaste)
        clips.favorite(stored)
        let saved = ContinuousClock.now + .seconds(2)
        while clips.snippets.isEmpty && ContinuousClock.now < saved {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(clips.rows(snippets: true, query: "常用").map(\.text), [stored.text])
        XCTAssertEqual(try repo.items(snippets: true).map(\.text), [stored.text])
        XCTAssertEqual(try repo.items(snippets: false).map(\.id), [stored.id])
        XCTAssertFalse(clips.hasSelectableFavoriteGroups, "仅默认常用分组时保持一键直达")

        // 创建多个常用片段分组后，应激活分组选择并支持将剪贴板历史添加到指定分组。
        _ = try repo.createSnippetGroup("AI相关")
        _ = try repo.createSnippetGroup("服务器命令")
        try repo.record("ssh root@example.com", source: "终端", now: .now.addingTimeInterval(1), days: 7, limit: 10)
        clips.refresh()
        let secondDeadline = ContinuousClock.now + .seconds(2)
        while (clips.snippetLibrary.groups.count < 3 || clips.history.count < 2) && ContinuousClock.now < secondDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(clips.hasSelectableFavoriteGroups)
        let cmdItem = try XCTUnwrap(clips.rows(snippets: false, query: "ssh").first)
        clips.favorite(cmdItem, group: "服务器命令")
        let targetDeadline = ContinuousClock.now + .seconds(2)
        while clips.snippets.count < 2 && ContinuousClock.now < targetDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let serverGroup = try XCTUnwrap(clips.snippetLibrary.groups.first { $0.name == "服务器命令" })
        XCTAssertEqual(clips.rows(snippets: true, query: "", group: serverGroup.id).map(\.text), ["ssh root@example.com"])
    }

    @MainActor func testWorkspaceTextAndResultSurviveViewRecreation() {
        let capture = CaptureController(translationClient: {
            XCTFail("同语种翻译无需访问服务")
            throw TranslationError.invalidResponse
        })
        defer { capture.shutdown() }
        let first = capture.workspaceTranslation
        first.input = "保留手稿"
        first.source = .chinese
        first.target = .chinese
        first.run()
        let reopened = capture.workspaceTranslation
        XCTAssertTrue(first === reopened)
        XCTAssertEqual(reopened.input, "保留手稿")
        XCTAssertEqual(reopened.model.output.first?.text, "保留手稿")
    }
}
