import AppKit
import SwiftUI
import XCTest
@testable import Shoubian

final class DeepSeekTranslationTests: XCTestCase {
    func testBatchedRequestCarriesOnlyTextAndRestoresMatchingGeometry() async throws {
        let endpoint = try TranslationEndpoint(baseURL: " https://example.test/v1/ ", model: " custom-model ")
        let client = DeepSeekClient(endpoint: endpoint, key: "fixture") { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.test/v1/chat/completions")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(payload["model"] as? String, "custom-model")
            let messages = try XCTUnwrap(payload["messages"] as? [[String: String]])
            let input = try XCTUnwrap(messages.last?["content"])
            XCTAssertTrue(input.contains("West")); XCTAssertFalse(input.contains("rect"))
            let json = #"{"segments":[{"id":1,"text":"东"},{"id":0,"text":"西"}]}"#
            let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": json]]]])
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let blocks = [OCRBlock(text: "West", rect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.1)),
                      OCRBlock(text: "East", rect: CGRect(x: 0.6, y: 0.1, width: 0.2, height: 0.1))]
        let result = try await client.translate(blocks, source: .english, target: .chinese)
        XCTAssertEqual(result.map(\.text), ["西","东"])
        XCTAssertEqual(result.map(\.rect), blocks.map(\.rect))
    }

    func testRejectsMissingSegmentAndUnauthorizedReply() async throws {
        let endpoint = try TranslationEndpoint(baseURL: TranslationEndpoint.preset, model: "deepseek-chat")
        XCTAssertThrowsError(try TranslationEndpoint(baseURL: "http://example.test/v1", model: "test"))
        XCTAssertThrowsError(try TranslationEndpoint(baseURL: "https://key@example.test/v1", model: "test"))
        for status in [200, 401] {
            let client = DeepSeekClient(endpoint: endpoint, key: "fixture") { request in
                let broken = #"{"choices":[{"message":{"content":"{\"segments\":[]}"}}]}"#
                return (Data(broken.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            do {
                _ = try await client.translate([OCRBlock(text: "Hello", rect: .zero)], source: .english, target: .chinese)
                XCTFail("不完整的结果或鉴权错误应报告失败")
            } catch TranslationError.invalidResponse { XCTAssertEqual(status, 200) }
              catch TranslationError.http(let code) { XCTAssertEqual(code, 401) }
        }
    }

    @MainActor
    func testDirectCaptureRetainsRecognizedTextForRetry() async throws {
        _ = NSApplication.shared
        let size = CGSize(width: 440, height: 90)
        let paper = NSImage(size: size, flipped: false) { bounds in
            NSColor(calibratedRed: 1, green: 0.96, blue: 0.82, alpha: 1).setFill(); bounds.fill()
            NSColor.systemOrange.setFill(); CGRect(x: 8, y: 62, width: 18, height: 18).fill()
            ("Good morning." as NSString).draw(at: NSPoint(x: 42, y: 20),
                withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
            return true
        }
        let image = try XCTUnwrap(paper.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let endpoint = try TranslationEndpoint(baseURL: "https://example.test/v1", model: "fixture")
        var configured = false
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let capture = CaptureController(translationClient: {
            guard configured else { throw TranslationError.missingKey }
            return DeepSeekClient(endpoint: endpoint, key: "fixture") { request in
                let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                let prompt = try XCTUnwrap((payload["messages"] as? [[String: String]])?.first?["content"])
                let reply = prompt.contains("目标语言：日语") ? #"{"segments":[{"id":0,"text":"おはよう。"}]}"# : #"{"segments":[{"id":0,"text":"早上好。"}]}"#
                let body = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]])
                return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }, pasteboard: board)
        defer { capture.shutdown() }
        let screen = try XCTUnwrap(NSScreen.main)
        let region = CGRect(x: floor(screen.visibleFrame.midX - size.width/2), y: floor(screen.visibleFrame.midY),
                            width: size.width, height: size.height)
        let panel = capture.showSelector(on: screen, frame: region,
                                         image: image, direct: true)
        let selector = try XCTUnwrap(panel.contentView as? RegionSelector)
        selector.onSelect?(CGRect(origin: .zero, size: size), nil)
        let window = try XCTUnwrap(NSApp.windows.compactMap { $0 as? CapturePanel }.first { $0.title == "截图翻译" && $0.isVisible })
        XCTAssertEqual(window.frame, region)
        let toolbar = try XCTUnwrap(window.childWindows?.first { $0.title == "截图翻译工具栏" })
        XCTAssertTrue(toolbar.isVisible)
        XCTAssertLessThan(toolbar.frame.maxY, window.frame.minY)
        let view = try XCTUnwrap(window.contentView?.subviews.first as? NSHostingView<TranslationOverlay>)
        let session = view.rootView.desktop
        let document = view.rootView.document
        let end = ContinuousClock.now + .seconds(10)
        while [.working, .recognizing].contains(session.translation.phase) && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(session.translation.phase, .failed(TranslationError.missingKey.localizedDescription))
        let original = try XCTUnwrap(session.original.first)
        XCTAssertTrue(original.text.lowercased().contains("good morning"))
        configured = true
        session.target = .chinese
        try await waitForResult(session.translation)
        func waitForPlacement(_ text: String) async throws -> TranslatedPlacement {
            let end = ContinuousClock.now + .seconds(2)
            while document.placements.first?.text != text && ContinuousClock.now < end {
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(15))
            }
            let placement = try XCTUnwrap(document.placements.first)
            XCTAssertEqual(placement.text, text)
            return placement
        }
        func click(_ box: CGRect) throws {
            let point = document.convert(CGPoint(x: box.midX, y: box.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            }
        }
        let translated = try await waitForPlacement("早上好。")
        try click(translated.frame)
        XCTAssertEqual(board.string(forType: .string), "早上好。")
        XCTAssertTrue(window.isVisible)
        session.showsOriginal = true
        let recognized = try await waitForPlacement(original.text)
        try click(recognized.sourceFrame)
        XCTAssertEqual(board.string(forType: .string), original.text)
        session.target = .japanese
        try await waitForResult(session.translation)
        XCTAssertFalse(session.showsOriginal)
        XCTAssertEqual(session.translation.output.first?.text, "おはよう。")
        let controls = try XCTUnwrap(toolbar.contentView as? NSHostingView<TranslationToolbar>)
        controls.rootView.edit()
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(toolbar.isVisible)
        let textWindow = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title == "截图翻译" })
        let editor = try XCTUnwrap((textWindow.contentView as? NSHostingView<TextTranslationView>)?.rootView.editor)
        XCTAssertEqual(editor.input, original.text)
        XCTAssertEqual(editor.target, .japanese)
        XCTAssertEqual(editor.model.translatedText, "おはよう。")
        XCTAssertEqual(editor.history.first?.output, editor.model.translatedText)
        XCTAssertEqual(editor.model.phase, .ready)
        textWindow.close()
    }

    @MainActor
    func testOverlayDisplaysRecognizedTextPreviewWhileTranslating() async throws {
        _ = NSApplication.shared
        let size = CGSize(width: 440, height: 90)
        let paper = NSImage(size: size, flipped: false) { bounds in
            NSColor.white.setFill(); bounds.fill()
            ("Good morning." as NSString).draw(at: NSPoint(x: 42, y: 20),
                withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
            return true
        }
        let image = try XCTUnwrap(paper.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let endpoint = try TranslationEndpoint(baseURL: "https://example.test/v1", model: "fixture")
        var releaseReply: CheckedContinuation<Void, Never>?
        let clientFactory: DeepSeekClient.Factory = {
            DeepSeekClient(endpoint: endpoint, key: "fixture") { request in
                await withCheckedContinuation { continuation in
                    Task { @MainActor in releaseReply = continuation }
                }
                let reply = #"{"segments":[{"id":0,"text":"早上好。"}]}"#
                let body = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]])
                return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let controller = CaptureController(translationClient: clientFactory)
        defer {
            releaseReply?.resume()
            controller.shutdown()
        }
        let session = DesktopTranslation(image: image, client: clientFactory)
        session.target = .chinese
        let panel = controller.presentTranslation(session, in: CGRect(x: 80, y: 120, width: size.width, height: size.height), orderFront: false)
        let view = try XCTUnwrap(panel.contentView?.subviews.first as? NSHostingView<TranslationOverlay>)
        let document = view.rootView.document
        session.retry()
        // 等待识别完成并进入翻译中状态
        let end = ContinuousClock.now + .seconds(10)
        while (session.translation.phase != .working || releaseReply == nil) && ContinuousClock.now < end {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertEqual(session.translation.phase, .working)
        XCTAssertTrue(session.isPreviewingRecognizedText)
        XCTAssertFalse(session.original.isEmpty)
        XCTAssertEqual(session.visibleBlocks, session.original)
        // 确认浮层在翻译返回前已经刷新显示识别到的原文
        let previewDeadline = ContinuousClock.now + .seconds(2)
        while (document.placements.isEmpty || !document.previewing) && ContinuousClock.now < previewDeadline {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertTrue(document.previewing)
        XCTAssertTrue(document.placements.first?.text.lowercased().contains("good morning") == true)
        // 放行翻译结果，确认无缝切换为译文并退出预览态
        let resume = try XCTUnwrap(releaseReply)
        releaseReply = nil
        resume.resume()
        try await waitForResult(session.translation)
        XCTAssertFalse(session.isPreviewingRecognizedText)
        let readyDeadline = ContinuousClock.now + .seconds(2)
        while (document.previewing || document.placements.first?.text != "早上好。") && ContinuousClock.now < readyDeadline {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertFalse(document.previewing)
        XCTAssertEqual(document.placements.first?.text, "早上好。")
    }

    @MainActor
    func testDeadlinesPreventLateResultsOverwritingRetry() async throws {
        let model = TranslationModel(recognitionTimeout: .milliseconds(60), translationTimeout: .milliseconds(60), client: {
            try await Task.sleep(for: .seconds(10))
            throw TranslationError.missingKey
        })
        defer { model.stop() }
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        var pending: CheckedContinuation<[OCRBlock], Never>?
        model.recognize(image, using: { _ in await withCheckedContinuation { pending = $0 } }) { _, _ in
            XCTFail("已超时的识别不能开始翻译")
        }
        func waitForFailure(_ stage: TranslationModel.Phase) async throws {
            let end = ContinuousClock.now + .seconds(2)
            while model.phase == stage && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
            guard case .failed(let reason) = model.phase else { XCTFail("应显示超时"); return }
            XCTAssertTrue(reason.contains("超时"))
        }
        try await waitForFailure(.recognizing)
        let blocks = [OCRBlock(text: "test", rect: .zero)]
        model.run(blocks, source: .english, target: .chinese)
        try await waitForFailure(.working)
        model.run(blocks, source: .english, target: .english)
        try XCTUnwrap(pending).resume(returning: blocks)
        await Task.yield()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.output, blocks)
    }

    @MainActor
    func testConfiguredRelayForTextAndRecognizedImage() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SHOUBIAN_DEEPSEEK_LIVE"] == "1", let key = env["PUAR_AI_API_KEY"], !key.isEmpty else {
            throw XCTSkip("仅在显式启用付费联调时调用在线接口。")
        }
        let endpoint = try TranslationEndpoint(baseURL: env["PUAR_AI_BASE_URL"] ?? TranslationEndpoint.preset,
                                              model: TranslationEndpoint.defaultModel)
        let client = DeepSeekClient(endpoint: endpoint, key: key)
        let editor = TextTranslator(text: "Good morning.", notice: "", client: { client })
        editor.target = .chinese
        editor.run()
        try await waitForResult(editor.model)
        XCTAssertTrue(editor.model.output.first?.text.contains("早") == true)

        let text = NSImage(size: NSSize(width: 440, height: 90), flipped: false) { bounds in
            NSColor.white.setFill(); bounds.fill()
            ("Good morning." as NSString).draw(at: NSPoint(x: 22, y: 20),
                withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
            return true
        }
        let image = try XCTUnwrap(text.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let desktop = DesktopTranslation(image: image, client: { client })
        desktop.retry()
        let clock = ContinuousClock(), end = clock.now + .seconds(120)
        while desktop.translation.phase == .recognizing && clock.now < end { try await Task.sleep(for: .milliseconds(50)) }
        try await waitForResult(desktop.translation)
        let block = try XCTUnwrap(desktop.translation.output.first)
        XCTAssertTrue(block.rect.width > 0 && block.rect.height > 0)
        XCTAssertFalse(block.text.lowercased().contains("good morning"))
    }

    func testThinkingTagsFenceAndMultiBatchConcurrencyAndRetry() async throws {
        let endpoint = try TranslationEndpoint(baseURL: "https://example.test/v1", model: "gemini-2.5-flash")
        let lock = NSLock()
        var attemptsByBatch = [String: Int]()
        let client = DeepSeekClient(endpoint: endpoint, key: "fixture") { request in
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let input = try XCTUnwrap((payload["messages"] as? [[String: String]])?.last?["content"])
            let attempt: Int = lock.withLock {
                let next = (attemptsByBatch[input] ?? 0) + 1
                attemptsByBatch[input] = next
                return next
            }
            let inputObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
            let inputSegments = try XCTUnwrap(inputObj["segments"] as? [[String: Any]])
            // 验证每批均为 0 基局部编号。
            let inputIDs = inputSegments.compactMap { $0["id"] as? Int }
            XCTAssertEqual(inputIDs, Array(0..<inputSegments.count))
            // 第一批首次模拟 503 瞬时故障，验证自动重试机制。
            if inputIDs.count == 8 && input.contains("Line 0") && attempt == 1 {
                return (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!)
            }
            let translatedSegments: [[String: Any]] = inputSegments.enumerated().map { idx, seg in
                let raw = (seg["text"] as? String) ?? ""
                return ["id": "\(idx)", "translation": "译_" + raw]
            }
            let jsonData = try JSONSerialization.data(withJSONObject: ["segments": translatedSegments])
            let content = "<think>内部思考内容</think>\n以下是翻译结果：\n```json\n" + String(decoding: jsonData, as: UTF8.self) + "\n```"
            let body = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        // 包含 10 段可译文本与 1 段纯符号/数字块（应免译直通）。
        var blocks = (0..<10).map { OCRBlock(text: "Line \($0)", rect: CGRect(x: 0, y: CGFloat($0) * 0.05, width: 0.5, height: 0.04)) }
        blocks.insert(OCRBlock(text: "2026-12-22 10:24", rect: .zero), at: 4)
        var partialUpdates = 0
        let result = try await client.translate(blocks, source: .english, target: .chinese) { _ in
            partialUpdates += 1
        }
        XCTAssertEqual(result.count, 11)
        XCTAssertEqual(result[4].text, "2026-12-22 10:24")
        XCTAssertEqual(result[0].text, "译_Line 0")
        XCTAssertEqual(result[10].text, "译_Line 9")
        XCTAssertGreaterThanOrEqual(partialUpdates, 1)
    }

    @MainActor
    func testTranslationOverlaySurvivesOtherAppActivation() async throws {
        _ = NSApplication.shared
        let image = try XCTUnwrap(SyntheticPaper.blankImage())
        let controller = CaptureController(translationClient: {
            try await Task.sleep(for: .seconds(5))
            throw TranslationError.missingKey
        })
        defer { controller.shutdown() }
        let session = DesktopTranslation(image: image)
        let panel = controller.presentTranslation(session, in: CGRect(x: 100, y: 120, width: 220, height: 100), orderFront: false)
        // 模拟用户点击其他应用（如浏览器/PDF）激活通知，截屏翻译浮层应保持在线。
        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            NSWorkspace.shared.notificationCenter.post(
                name: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                userInfo: [NSWorkspace.applicationUserInfoKey: finder]
            )
        }
        await Task.yield()
        XCTAssertNotNil(panel.contentView)
    }

    func testMixedChineseEnglishDetectionFollowsTargetPreference() {
        let key = "capture.translation.target", defaults = UserDefaults.standard
        let old = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(old.merging([key: "zh-Hans"]) { _, new in new }, forName: UserDefaults.argumentDomain)
        defer {
            defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
            defaults.setVolatileDomain(old, forName: UserDefaults.argumentDomain)
        }
        let mixed = "设置 Connection timed out while connecting to server please retry"
        XCTAssertEqual(CaptureLanguage.detect(mixed), .english)
        XCTAssertEqual(CaptureLanguage.detect("这是一段纯粹的中文说明文字。"), .chinese)
    }

    @MainActor private func waitForResult(_ model: TranslationModel) async throws {
        let clock = ContinuousClock(), end = clock.now + .seconds(125)
        while model.phase == .working && clock.now < end { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.phase, .ready, model.phase.message)
    }
}
