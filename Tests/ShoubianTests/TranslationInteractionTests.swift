import AppKit
import SwiftUI
import XCTest
@testable import Shoubian

final class TranslationInteractionTests: XCTestCase {
    @MainActor func testServiceDraftProtectsChangedFieldsAndKeyWithoutStoringTheDraft() throws {
        let suite = "puar.test.service-draft." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AIServiceStore(defaults: defaults)
        let first = UUID(), second = UUID()
        var prompts = 0, allow = false
        store.confirmDiscard = { prompts += 1; return allow }
        let original = AIProvider(name: "样例", format: .chat, baseURL: "https://example.test/v1", model: "demo")
        var draft = original
        XCTAssertFalse(AIProviderEditor.hasChanges(draft, original: original, key: "", deletingKey: false))
        XCTAssertTrue(AIProviderEditor.hasChanges(draft, original: original, key: "fixture", deletingKey: false))
        XCTAssertTrue(AIProviderEditor.hasChanges(draft, original: original, key: "", deletingKey: true))
        draft.model = "another"
        XCTAssertTrue(AIProviderEditor.hasChanges(draft, original: original, key: "", deletingKey: false))
        XCTAssertTrue(store.canLeaveEditors())
        store.setEdited(true, session: first)
        store.setEdited(true, session: second)
        store.setEdited(false, session: first)
        XCTAssertFalse(store.canLeaveEditors())
        allow = true
        XCTAssertTrue(store.canLeaveEditors())
        allow = false
        XCTAssertFalse(store.canLeaveEditors())
        store.setEdited(false, session: second)
        XCTAssertTrue(store.canLeaveEditors())
        XCTAssertEqual(prompts, 3)
        XCTAssertNil(defaults.data(forKey: AIConfiguration.key))
    }

    @MainActor func testEditedTranslationHasOneCloseDecisionAndOnlyReturnsAfterConfirmation() throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        let controller = CaptureController(translationClient: {
            XCTFail("空白草稿不应发起请求")
            throw TranslationError.missingKey
        }, pasteboard: board)
        defer { controller.shutdown(); board.releaseGlobally() }
        var returns = 0, decisions = 0
        var allow = false
        controller.confirmDiscardTranslation = { decisions += 1; return allow }
        controller.translateText("") { returns += 1 }
        let window = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title == "文本翻译" })
        let content = try XCTUnwrap(window.contentView as? NSHostingView<TextTranslationView>)
        let editor = content.rootView.editor
        editor.input = "输入到一半的原文"
        content.rootView.close()
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(returns, 0)
        XCTAssertEqual(decisions, 1)
        XCTAssertEqual(editor.input, "输入到一半的原文")
        allow = true
        window.performClose(nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(returns, 1)
        XCTAssertEqual(decisions, 2)
        XCTAssertTrue(controller.requestCloseTranslationTools())
        XCTAssertEqual(decisions, 2)
    }

    func testLanguageSearchRanksCodesAndPreservesSelectionChoices() {
        let choices = CaptureLanguage.allCases
        XCTAssertEqual(CaptureLanguage.matching(" EN ", in: choices).first, .english)
        XCTAssertEqual(CaptureLanguage.matching("es", in: choices).first?.rawValue, "es")
        XCTAssertEqual(CaptureLanguage.matching("zh_CN", in: choices).first, .chinese)
        XCTAssertEqual(CaptureLanguage.matching("zh-tw", in: choices).first?.rawValue, "zh-Hant")
        XCTAssertEqual(CaptureLanguage.matching("自动选择", in: choices, automatic: "自动选择"), [.automatic])
        XCTAssertEqual(CaptureLanguage.matching("  ", in: choices), choices)
        XCTAssertTrue(CaptureLanguage.matching("auto", in: CaptureLanguage.targets).isEmpty)
        XCTAssertTrue(CaptureLanguage.matching("fr", in: [.english, .chinese]).isEmpty)
    }

    @MainActor func testProtectedAndFilePasteboardsDoNotReplaceTranslationDraft() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let editor = TextTranslator(text: "保留原文", notice: "", client: {
            XCTFail("不应发起请求")
            throw TranslationError.missingKey
        })
        for type in ["com.apple.is-remote-clipboard", "org.nspasteboard.ConcealedType", "example.password", NSPasteboard.PasteboardType.fileURL.rawValue] {
            pasteboard.clearContents()
            pasteboard.setString("unknown", forType: .string)
            pasteboard.setString("marker", forType: .init(type))
            editor.pasteAndTranslate(from: pasteboard)
            XCTAssertEqual(editor.input, "保留原文")
            XCTAssertFalse(editor.notice.isEmpty)
            XCTAssertEqual(editor.model.phase, .idle)
        }
        pasteboard.clearContents()
        pasteboard.setString("unknown", forType: .string)
        pasteboard.setString("com.apple.Passwords", forType: ImagePasteboard.sourceType)
        editor.pasteAndTranslate(from: pasteboard)
        XCTAssertEqual(editor.input, "保留原文")
        XCTAssertTrue(editor.notice.contains("已跳过"))
        editor.clear()
        editor.notice = "提示"
        editor.clear()
        XCTAssertEqual(editor.notice, "")
    }

    @MainActor func testReselectingLanguagePreservesOutputAndDuplicateSubmitIsIgnored() async throws {
        var requests = 0
        let editor = TextTranslator(text: "Hello", notice: "", client: {
            requests += 1
            try await Task.sleep(for: .seconds(4))
            throw TranslationError.missingKey
        })
        defer { editor.model.stop() }
        let item = TranslationHistoryItem(id: UUID(), source: .english, target: .chinese,
                                          input: "Hello", output: "你好", date: .now)
        editor.restore(item)
        editor.source = .english
        editor.target = .chinese
        XCTAssertEqual(editor.model.translatedText, "你好")
        editor.run()
        try await Task.sleep(for: .milliseconds(20))
        editor.run()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(requests, 1)
        editor.restore(item)
        await Task.yield()
        XCTAssertEqual(editor.model.phase, .ready)
        XCTAssertEqual(editor.model.translatedText, "你好")
    }

    @MainActor func testTranslationPlaceholderDoesNotInterceptClicks() {
        _ = NSApplication.shared
        let container = AutoGrowingTranslationTextView.ContainerView(frame: .init(x: 0, y: 0, width: 350, height: 80))
        container.placeholderField.stringValue = "输入或粘贴原文"
        container.layoutSubtreeIfNeeded()
        XCTAssertNil(container.placeholderField.hitTest(.init(x: 12, y: 10)))
    }

    @MainActor func testMinimumTranslationWindowAndCompactServiceCatalogFitLongNames() async throws {
        _ = NSApplication.shared
        let suite = "shoubian.translation.layout.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let provider = AIProvider(name: "本机工作室专用简体中文翻译服务", format: .chat, baseURL: "http://127.0.0.1:11434/v1",
                                  model: "local-example-translation-model-2026-12", requiresKey: false)
        let store = AIServiceStore(defaults: defaults)
        store.configuration = AIConfiguration(providers: [provider], translationServices: [provider.id])
        let editor = TextTranslator(text: "", notice: "", defaults: defaults)
        editor.selectProvider(provider.id)
        editor.restore(.init(id: UUID(), source: .english, target: .chinese, input: "Good morning.", output: "早上好。", date: .now))
        let directory = ProcessInfo.processInfo.environment["SHOUBIAN_TRANSLATION_LAYOUT_EVIDENCE"].map { URL(fileURLWithPath: $0) }
        if let directory { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        for scheme in [ColorScheme.light, .dark] {
            let content = TextTranslationView(editor: editor, model: editor.model, aiStore: store,
                                              settings: {}, closeTitle: "返回剪贴板", close: {})
            let catalog = ScrollView { AIServiceSettings(store: store).padding(12) }.background(HandworkStyle.canvas)
            for (name, view, size) in [
                ("translation", AnyView(content), CGSize(width: 420, height: 320)),
                ("services", AnyView(catalog), CGSize(width: 420, height: 450))
            ] {
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                                      backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                defer { window.close() }
                window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme)
                    .environment(\.locale, Locale(identifier: "zh_CN")).environment(\.appearsActive, true))
                window.contentView = host
                window.setContentSize(size)
                for _ in 0..<3 {
                    host.layoutSubtreeIfNeeded()
                    host.displayIfNeeded()
                    try await Task.sleep(for: .milliseconds(20))
                }
                XCTAssertFalse(window.isVisible)
                XCTAssertEqual(host.bounds.size, size)
                if let directory {
                    let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: image)
                    let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                    try data.write(to: directory.appendingPathComponent("\(name)-\(scheme).png"), options: .atomic)
                }
            }
        }
    }
}
