import AppKit
import AVFAudio
import SwiftUI
import XCTest
@testable import Shoubian

@MainActor
final class SelectionTranslationTests: XCTestCase {
    func testEditedSelectionSurvivesPassiveDismissalFailedReadAndCancelledReplacement() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let point = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        let board = NSPasteboard.withUniqueName()
        let popup = SelectionTranslation(board: board, client: { throw URLError(.notConnectedToInternet) }, settings: {})
        defer { popup.dismiss(); board.releaseGlobally() }
        var decisions = 0, allow = false
        popup.confirmDiscard = { decisions += 1; return allow }
        popup.present(.success(try SelectedPassage("Initial")), pointer: point)
        let editor = try XCTUnwrap(popup.editor)
        editor.input = "已修改的原文"
        popup.dismissIfTransient()
        popup.present(.failure(.noText), pointer: point)
        popup.present(.success(try SelectedPassage(editor.input)), pointer: point)
        XCTAssertEqual(decisions, 0)
        XCTAssertTrue(popup.editor === editor)
        popup.requestDismiss()
        popup.present(.success(try SelectedPassage("Replacement")), pointer: point)
        XCTAssertTrue(popup.editor === editor)
        XCTAssertEqual(editor.input, "已修改的原文")
        XCTAssertEqual(decisions, 2)
        allow = true
        popup.present(.success(try SelectedPassage("Replacement")), pointer: point)
        XCTAssertEqual(popup.editor?.input, "Replacement")
        XCTAssertFalse(popup.hasEditedInput)
        popup.dismissIfTransient()
        XCTAssertNil(popup.panel)
        XCTAssertEqual(decisions, 3)
    }

    func testEditedSelectionParticipatesInModuleAndQuitDecisions() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = NSPasteboard.withUniqueName()
        let controller = CaptureController(translationClient: { throw URLError(.notConnectedToInternet) }, pasteboard: board)
        defer { controller.shutdown(); board.releaseGlobally() }
        let popup = controller.selectionTranslation
        popup.present(.success(try SelectedPassage("Initial")), pointer: screen.visibleFrame.origin)
        popup.editor?.input = "新内容"
        var decisions = 0, allow = false
        controller.confirmDiscardTranslation = { decisions += 1; return allow }
        XCTAssertFalse(controller.canLeaveTranslationDrafts())
        XCTAssertFalse(controller.requestCloseTranslationTools())
        XCTAssertEqual(popup.editor?.input, "新内容")
        allow = true
        XCTAssertTrue(controller.requestCloseTranslationTools())
        XCTAssertNil(popup.editor)
        XCTAssertTrue(controller.canLeaveTranslationDrafts())
        XCTAssertEqual(decisions, 3)
    }

    func testVisiblePassageGrowsThroughTenWrappedLines() {
        _ = NSApplication.shared
        func height(_ text: String, width: CGFloat = 300) -> CGFloat {
            let host = NSHostingView(rootView: SelectionPassageView(text: text, language: .chinese).frame(width: width))
            return host.fittingSize.height
        }
        func lines(_ count: Int) -> String { Array(repeating: "阅读正文", count: count).joined(separator: "\n") }
        XCTAssertGreaterThan(height(lines(9)), height(lines(2)))
        XCTAssertGreaterThan(height(lines(10)), height(lines(9)))
        XCTAssertEqual(height(lines(11)), height(lines(10)), accuracy: 1)
        XCTAssertEqual(height(lines(40)), height(lines(10)), accuracy: 1)
        XCTAssertEqual(height(String(repeating: "阅读正文", count: 120)), height(lines(10)), accuracy: 1)
        XCTAssertGreaterThan(height(lines(1), width: 30), height(lines(1)))
    }

    func testFixedWindowSurvivesReplacingSelectionAndExplicitCloseClearsPin() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let point = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let popup = SelectionTranslation(board: board, client: { throw URLError(.notConnectedToInternet) }, settings: {})
        defer { popup.dismiss() }
        popup.present(.success(try SelectedPassage("First selection")), pointer: point)
        let original = try XCTUnwrap(popup.panel)
        popup.state.pinned = true
        popup.present(.success(try SelectedPassage("Another selection")), pointer: point)
        XCTAssertTrue(popup.panel === original)
        XCTAssertTrue(original.isVisible)
        XCTAssertTrue(popup.state.pinned)
        XCTAssertEqual(popup.editor?.input, "Another selection")
        popup.dismiss()
        XCTAssertFalse(original.isVisible)
        XCTAssertFalse(popup.state.pinned)
    }

    func testSystemVoiceSelectionIsAppliedAndRememberedPerLanguage() throws {
        let suite = "puar.test.voice." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let speech = SelectionSpeech(defaults: defaults)
        let voices = SelectionSpeech.voices(for: .english)
        guard let voice = voices.last else { throw XCTSkip("当前系统未安装英语声音。") }
        speech.choose(voice, language: .english, text: "Hello", section: "source")
        let reopened = SelectionSpeech(defaults: defaults)
        XCTAssertEqual(reopened.utterance(for: "Hello", language: .english)?.voice?.identifier, voice.identifier)
        XCTAssertNil(reopened.preferences["zh-CN"])
        reopened.choose(nil, language: .english, text: "Hello", section: "source")
        XCTAssertTrue(SelectionSpeech(defaults: defaults).preferences.isEmpty)
        XCTAssertNil(reopened.utterance(for: "", language: .english))
    }

    func testShortcutAndPlacementOnSecondaryScreen() throws {
        XCTAssertEqual(ToolAction.selectionTranslation.initial?.display, "⌃⌥S")
        let screen = CGRect(x: -1440, y: -300, width: 1440, height: 860)
        for point in [CGPoint(x: -1430, y: -280), CGPoint(x: -10, y: 520)] {
            let selection = CGRect(origin: point, size: CGSize(width: 8, height: 15))
            let frame = SelectionTranslation.frame(near: selection, visible: screen, height: 270)
            XCTAssertTrue(screen.contains(frame))
            XCTAssertFalse(frame.intersects(selection))
        }
        XCTAssertThrowsError(try SelectedPassage(" \n "))
        XCTAssertThrowsError(try SelectedPassage(String(repeating: "选", count: TextTranslator.limit + 1)))
    }

    func testCompatibilityCopyRestoresMultipleFormatsAndItems() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = NSPasteboardItem(), second = NSPasteboardItem()
        first.setString("previous", forType: .string)
        first.setData(Data([1, 2, 3]), forType: .rtf)
        second.setString("second", forType: .string)
        board.writeObjects([first, second])
        var restoredChange: Int?
        let text = try await SelectionReader.copySelection(on: board, source: "example.editor", isCurrent: { true }, sendCopy: {
            board.clearContents()
            board.setString("selected", forType: .string)
        }, started: {}, finished: { restoredChange = $0 })
        XCTAssertEqual(text, "selected")
        XCTAssertEqual(board.pasteboardItems?.map { $0.string(forType: .string) }, ["previous", "second"])
        XCTAssertEqual(board.pasteboardItems?.first?.data(forType: .rtf), Data([1, 2, 3]))
        XCTAssertEqual(restoredChange, board.changeCount)
    }

    func testEmptyCopyAndForeignOrProtectedClipboardNeverTranslateOldText() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("old", forType: .string)
        let before = board.changeCount
        do {
            _ = try await SelectionReader.copySelection(on: board, source: nil, isCurrent: { true }, sendCopy: {}, started: {}, finished: { _ in })
            XCTFail("未复制新选区")
        } catch { XCTAssertEqual(error as? SelectionIssue, .noText) }
        XCTAssertEqual(before, board.changeCount)
        do {
            _ = try await SelectionReader.copySelection(on: board, source: "editor", isCurrent: { true }, sendCopy: {
                board.clearContents()
                board.setString("concurrent", forType: .string)
                board.setString("other.app", forType: ImagePasteboard.sourceType)
            }, started: {}, finished: { XCTAssertNil($0) })
            XCTFail("应保留其他应用刚复制的内容")
        } catch { XCTAssertEqual(error as? SelectionIssue, .noText) }
        XCTAssertEqual(board.string(forType: .string), "concurrent")
        board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        do {
            _ = try await SelectionReader.copySelection(on: board, source: nil, isCurrent: { true }, sendCopy: { XCTFail() },
                                                       started: {}, finished: { _ in })
            XCTFail("应跳过受保护的剪贴板")
        } catch { XCTAssertEqual(error as? SelectionIssue, .clipboardBusy) }
    }

    func testPopupTranslatesSelectedTextWithoutTakingFocusAndDiscardsOldResult() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let endpoint = try TranslationEndpoint(baseURL: "https://example.test/v1", model: "fixture")
        let popup = SelectionTranslation(board: board, client: {
            DeepSeekClient(endpoint: endpoint, key: "fixture") { request in
                let reply = #"{"segments":[{"id":0,"text":"已翻译的选区"}]}"#
                let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]])
                return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }, settings: {})
        defer { popup.dismiss() }
        let point = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        popup.present(.success(try SelectedPassage("This is the selected sentence.")), pointer: point)
        let panel = try XCTUnwrap(popup.panel), editor = try XCTUnwrap(popup.editor)
        let deadline = ContinuousClock.now + .seconds(4)
        while editor.model.phase == .working, .now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertEqual(editor.model.translatedText, "已翻译的选区")
        popup.dismiss()
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(editor.model.translatedText.isEmpty)
        popup.present(.failure(.noText), pointer: point)
        XCTAssertEqual(popup.editor?.model.phase, .idle)
    }

    func testEditingSourceTextInSelectionPopupUpdatesInputAndRetranslates() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let endpoint = try TranslationEndpoint(baseURL: "https://example.test/v1", model: "fixture")
        var translatedInputs: [String] = []
        let popup = SelectionTranslation(board: board, client: {
            DeepSeekClient(endpoint: endpoint, key: "fixture") { request in
                let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let translated = body.contains("Clipy manager") ? "Clipy 管理器" : "剪辑"
                translatedInputs.append(body)
                let reply = #"{"segments":[{"id":0,"text":"\#(translated)"}]}"#
                let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]])
                return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }, settings: {})
        defer { popup.dismiss() }

        let point = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        popup.present(.success(try SelectedPassage("clipy")), pointer: point)
        let panel = try XCTUnwrap(popup.panel)
        let editor = try XCTUnwrap(popup.editor)
        let firstDeadline = ContinuousClock.now + .seconds(4)
        while editor.model.phase == .working, .now < firstDeadline { try await Task.sleep(for: .milliseconds(15)) }
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertEqual(editor.model.translatedText, "剪辑")

        func findTextView(in view: NSView) -> SelectionEditableTextView? {
            if let match = view as? SelectionEditableTextView { return match }
            return view.subviews.lazy.compactMap(findTextView).first
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        let textView = try XCTUnwrap(panel.contentView.flatMap(findTextView))
        XCTAssertEqual(textView.string, "clipy")

        // 模拟用户在划词翻译弹窗中直接修改原文，再按回车重新翻译。
        textView.string = "Clipy manager"
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: textView)
        textView.delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: textView))
        XCTAssertEqual(editor.input, "Clipy manager")
        XCTAssertEqual(editor.model.phase, .idle)
        XCTAssertTrue(editor.model.translatedText.isEmpty)

        let handled = textView.delegate?.textView?(textView, doCommandBy: #selector(NSResponder.insertNewline(_:))) ?? false
        XCTAssertTrue(handled)
        let secondDeadline = ContinuousClock.now + .seconds(4)
        while editor.model.phase == .working || editor.model.translatedText.isEmpty, .now < secondDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertEqual(editor.model.translatedText, "Clipy 管理器")
        XCTAssertEqual(translatedInputs.count, 2)
    }
}
