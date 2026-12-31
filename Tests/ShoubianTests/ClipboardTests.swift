import XCTest
import AppKit
import ApplicationServices
@testable import Shoubian

final class ClipboardTests: XCTestCase {
    private let main = ClipScreen(frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                  visible: CGRect(x: 0, y: 32, width: 1512, height: 915),
                                  quartz: CGRect(x: 0, y: 0, width: 1512, height: 982))
    private let left = ClipScreen(frame: CGRect(x: -1920, y: -100, width: 1920, height: 1080),
                                  visible: CGRect(x: -1912, y: -96, width: 1912, height: 1048),
                                  quartz: CGRect(x: -1920, y: 2, width: 1920, height: 1080))
    private let above = ClipScreen(frame: CGRect(x: 96, y: 982, width: 1280, height: 800),
                                   visible: CGRect(x: 96, y: 982, width: 1280, height: 775),
                                   quartz: CGRect(x: 96, y: -800, width: 1280, height: 800))

    func testDistantPointerDoesNotWinAgainstTheAXInsertionPoint() throws {
        let pointer = CGPoint(x: 1300, y: 100)
        let range = CGRect(x: -1680, y: 250, width: 0, height: 18)
        let chosen = try XCTUnwrap(ClipAnchor.resolve(caret: range, selectionLength: 0, pointer: pointer, screens: [main, left]))
        XCTAssertTrue(chosen.atCaret)
        XCTAssertEqual(chosen.screen.frame, left.frame)
        XCTAssertEqual(chosen.rect, CGRect(x: -1680, y: 714, width: 0, height: 18))
        let frame = chosen.panelFrame(height: 320)
        XCTAssertEqual(frame.maxY, chosen.rect.minY - 5)
        XCTAssertLessThan(abs(frame.minX - range.minX), 20)
        XCTAssertFalse(frame.contains(pointer))
        let moved = try XCTUnwrap(ClipAnchor.resolve(caret: range, selectionLength: 0, pointer: CGPoint(x: 100, y: 840), screens: [main, left]))
        XCTAssertEqual(frame, moved.panelFrame(height: 320))
    }

    func testFallbackUsesPointerScreenForMissingSelectionLargeSelectionOrInvalidBounds() throws {
        let pointer = CGPoint(x: 170, y: 1380)
        let cases: [(CGRect?, Int?)] = [(nil, nil), (CGRect(x: 12, y: 45, width: 3, height: 16), 18),
            (CGRect(x: 12, y: 40, width: 180, height: 80), 0), (.zero, 0),
            (CGRect(x: 9999, y: 9999, width: 1, height: 22), 0), (CGRect(x: 30, y: 0, width: 1, height: 10), 0)]
        for (rect, n) in cases {
            let anchor = try XCTUnwrap(ClipAnchor.resolve(caret: rect, selectionLength: n, pointer: pointer, screens: [main, left, above]))
            XCTAssertFalse(anchor.atCaret)
            XCTAssertEqual(anchor.rect.origin, pointer)
            XCTAssertEqual(anchor.screen.frame, above.frame)
            XCTAssertTrue(above.visible.contains(anchor.panelFrame(height: 300)))
        }
    }

    func testCorrectsOnlyTheExplicitlyCorroboratedOneLineOffset() {
        let raw = CGRect(x: 284, y: 300, width: 0, height: 18)
        XCTAssertEqual(ClipAX.corroboratedCaret(raw, glyph: CGRect(x: 274, y: 318, width: 10, height: 18)),
                       CGRect(x: 284, y: 318, width: 0, height: 18))
        XCTAssertEqual(ClipAX.corroboratedCaret(raw, glyph: CGRect(x: 284, y: 300, width: 9, height: 18)), raw)
        XCTAssertNil(ClipAX.corroboratedCaret(raw, glyph: CGRect(x: 104, y: 318, width: 10, height: 18)))
        XCTAssertNil(ClipAX.corroboratedCaret(raw, glyph: CGRect(x: 284, y: 336, width: 9, height: 18)))
        XCTAssertNil(ClipAX.corroboratedCaret(raw, glyph: CGRect(x: 284, y: 318, width: 0, height: 18)))
    }

    func testRightBottomFlipsAboveAndClampsToSameScreen() throws {
        let caret = CGRect(x: 1508, y: 914, width: 1, height: 20)
        let anchor = try XCTUnwrap(ClipAnchor.resolve(caret: caret, selectionLength: 0, pointer: .zero, screens: [main]))
        let frame = anchor.panelFrame(height: 325)
        XCTAssertTrue(anchor.atCaret)
        XCTAssertGreaterThan(frame.minY, anchor.rect.maxY)
        XCTAssertEqual(frame.maxX, main.visible.maxX - 4)
        XCTAssertTrue(main.visible.contains(frame))
    }

    func testAboveMainScreenAndMixedCoordinateScaleWithSmallAvailableSpace() throws {
        // This deliberately supplies non-unity Quartz/AppKit extents to catch pixel/point multiplication.
        let display = ClipScreen(frame: above.frame, visible: above.visible,
                                 quartz: CGRect(x: 192, y: -1600, width: 2560, height: 1600))
        let anchor = try XCTUnwrap(ClipAnchor.resolve(caret: CGRect(x: 392, y: -800, width: 0, height: 36),
            selectionLength: 0, pointer: CGPoint(x: 32, y: 32), screens: [main, display]))
        XCTAssertEqual(anchor.rect, CGRect(x: 196, y: 1364, width: 0, height: 18))
        let frame = anchor.panelFrame(height: 800)
        XCTAssertTrue(display.visible.contains(frame))
        XCTAssertLessThan(frame.height, 800)
        XCTAssertFalse(frame.intersects(anchor.rect))
    }

    func testCapturePolicySkipsSensitiveMarkersAndExcludedSourcesBeforeTextRead() {
        let excludes: Set<String> = ["test.password-manager"]
        for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"] {
            XCTAssertFalse(ClipCapturePolicy.permits(types: ["public.utf8-plain-text", marker], reportedSource: nil, frontApp: nil, exclusions: excludes, secureInput: false))
        }
        XCTAssertFalse(ClipCapturePolicy.permits(types: [], reportedSource: nil, frontApp: nil, exclusions: [], secureInput: true))
        XCTAssertFalse(ClipCapturePolicy.permits(types: [], reportedSource: "Test.Password-Manager", frontApp: "sample", exclusions: excludes, secureInput: false))
        XCTAssertFalse(ClipCapturePolicy.permits(types: [], reportedSource: "sample", frontApp: "Test.Password-Manager", exclusions: excludes, secureInput: false))
        XCTAssertTrue(ClipCapturePolicy.permits(types: ["public.utf8-plain-text"], reportedSource: nil, frontApp: "sample", exclusions: excludes, secureInput: false))
    }

    func testEditingExclusionsKeepsBuiltInPasswordManagersProtected() {
        let stored = "com.apple.Passwords, com.Example.Private\nCOM.EXAMPLE.PRIVATE com.bitwarden.desktop"
        let custom = ClipCapturePolicy.customExclusions(in: stored)
        XCTAssertEqual(custom, ["com.Example.Private"])
        let exclusions = Set(custom.map { $0.lowercased() })
        for id in ["com.apple.Passwords", "com.1password.1password", "com.bitwarden.desktop", "com.Example.Private"] {
            XCTAssertFalse(ClipCapturePolicy.permits(types: [], reportedSource: id, frontApp: "example.editor", exclusions: exclusions, secureInput: false))
            XCTAssertFalse(ClipCapturePolicy.permits(types: [], reportedSource: nil, frontApp: id, exclusions: exclusions, secureInput: false))
        }
        XCTAssertFalse(ClipCapturePolicy.permits(types: [], reportedSource: "com.apple.Passwords", frontApp: nil, exclusions: [], secureInput: false))
        XCTAssertTrue(ClipCapturePolicy.permits(types: [], reportedSource: nil, frontApp: "example.editor", exclusions: exclusions, secureInput: false))
    }

    @MainActor
    func testResetTurnsOffCaptureWithoutShorteningRetentionOrDiscardingExclusions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = directory.appendingPathComponent("clipboard.sqlite")
        let domain = "shoubian.synthetic.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set(30, forKey: ClipPref.days)
        defaults.set(500, forKey: ClipPref.limit)
        defaults.set("example.private", forKey: ClipPref.excluded)
        for key in [ClipPref.history, ClipPref.paste, ClipPref.paused] { defaults.set(true, forKey: key) }
        let store = ClipRepository(url: url)
        try store.record("九天前的记录", source: "合成来源", now: Date().addingTimeInterval(-9 * 86400), days: 30, limit: 500)
        let controller = ClipboardController(defaults: defaults, pasteboard: board, database: url)
        defer { controller.shutdown() }
        controller.resetInteractionPreferences()
        XCTAssertFalse(controller.historyEnabled)
        XCTAssertFalse(controller.directPaste)
        XCTAssertFalse(controller.paused)
        XCTAssertEqual(controller.days, 30)
        XCTAssertEqual(controller.limit, 500)
        XCTAssertEqual(controller.customExclusions, ["example.private"])
        try store.prune(days: controller.days, limit: controller.limit, now: Date())
        XCTAssertEqual(try store.items(snippets: false).map(\.text), ["九天前的记录"])
    }

    func testLazyDatabaseLimitsExpiryScopedClearAndEditedSnippetSurviveReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = directory.appendingPathComponent("clipboard.sqlite")
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        let fixture = (1...9).map { "合成第\($0)行" }.joined(separator: "\n")
        let store = ClipRepository(url: url)
        XCTAssertEqual(try store.items(snippets: false), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try store.record(String(repeating: "a", count: 65537), source: "", now: start, days: 7, limit: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try store.record(fixture, source: "合成样本", now: start, days: 7, limit: 2)
        let first = try XCTUnwrap(store.items(snippets: false).first)
        try store.record(fixture, source: "新来源", now: start.addingTimeInterval(1), days: 7, limit: 2)
        let fresh = try store.items(snippets: false)
        XCTAssertEqual(fresh.map(\.id), [first.id])
        XCTAssertEqual(fresh.first?.source, "新来源")
        let snippet = try store.saveSnippet(text: first.text, name: "九行", group: "甲")
        try store.record("第二条", source: "", now: start.addingTimeInterval(2), days: 7, limit: 2)
        try store.record("第三条", source: "", now: start.addingTimeInterval(3), days: 7, limit: 2)
        XCTAssertEqual(try store.items(snippets: false).map(\.text), ["第三条", "第二条"])
        try store.prune(days: 7, limit: 2, now: start.addingTimeInterval(8 * 86400))
        XCTAssertTrue(try store.items(snippets: false).isEmpty)
        try store.saveSnippet(id: snippet, text: fixture, name: "已编辑", group: "乙")
        try store.record("合成\u{0000}文本", source: "", now: start, days: 7, limit: 2)
        XCTAssertEqual(try store.items(snippets: false).first?.text, "合成\u{0000}文本")
        try store.clearHistory()
        let reopened = ClipRepository(url: url)
        let kept = try XCTUnwrap(reopened.items(snippets: true).first)
        XCTAssertEqual(kept.text, fixture)
        XCTAssertEqual(kept.name, "已编辑")
        XCTAssertEqual(kept.group, "乙")
        XCTAssertTrue(kept.matches("第8行"))
        XCTAssertEqual(kept.id, snippet)
        try reopened.removeSnippet(snippet)
        XCTAssertTrue(try reopened.items(snippets: true).isEmpty)
    }

    func testRowPreviewUsesTextBeyondTheTitle() {
        func item(_ text: String, name: String = "") -> ClipItem {
            ClipItem(id: UUID(), text: text, source: "", date: Date(), name: name, group: "")
        }
        XCTAssertEqual(item("会议链接").title, "会议链接")
        XCTAssertTrue(item("会议链接\n").preview.isEmpty)
        XCTAssertTrue(item(String(repeating: "a", count: 250)).preview.isEmpty)
        XCTAssertEqual(item("周五评审\r\n\r\n时间待定\n带上清单").preview, "时间待定 带上清单")
        XCTAssertEqual(item("第一行\n第二行", name: "发布说明").preview, "第一行 第二行")
        XCTAssertEqual(item("林舟", name: "邮件签名").preview, "林舟")
        XCTAssertEqual(item("林舟\n产品组", name: "林舟").preview, "产品组")
    }

    func testSearchCombinesContentWithSourceOrSnippetGroup() {
        let clip = ClipItem(id: UUID(), text: "春季封面 校样", source: "Figma", date: Date(),
                            name: "印刷用稿", group: "Café")
        XCTAssertTrue(clip.matches(" figma   校样 "))
        XCTAssertTrue(clip.matches("cafe 印刷"))
        XCTAssertTrue(clip.matches("  \n"))
        XCTAssertFalse(clip.matches("figma 缺失词"))
    }

    func testSearchRanksLiteralPhrasesAndPreservesSpacesWithinEachField() {
        func clip(_ text: String, source: String = "") -> ClipItem {
            ClipItem(id: UUID(), text: text, source: source, date: Date(), name: "", group: "")
        }
        let joined = clip("发布周报", source: "Figma")
        let across = clip("周报第一版", source: "发布")
        let literal = clip("发布 周报", source: "Figma")
        let anotherLiteral = clip("下班前发布 周报")
        let history = [joined, across, literal, anotherLiteral]
        XCTAssertEqual(ClipSearchQuery("发布 周报").results(in: history), [literal, anotherLiteral, across])
        XCTAssertEqual(ClipSearchQuery("Figma 发布 周报").results(in: history), [literal])
        XCTAssertEqual(ClipSearchQuery("发布 周报   Figma").results(in: history), [literal])
    }

    func testStorageQueueSerializesConcurrentWritersAndDrainsBeforeShutdown() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("clipboard.sqlite")
        let storage = ClipStorageQueue(url: url)
        DispatchQueue.concurrentPerform(iterations: 35) { index in
            storage.perform { repository in
                do { _ = try repository.saveSnippet(text: "合成片段 \(index)", name: "", group: "并发样本") }
                catch { XCTFail("串行数据库写入失败") }
            }
        }
        storage.drain()
        let reopened = ClipRepository(url: url)
        XCTAssertEqual(Set(try reopened.items(snippets: true).map(\.text)), Set((0..<35).map { "合成片段 \($0)" }))
    }

    func testConfirmationClearsOnlyThePresentedHistoryRecords() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipRepository(url: folder.appendingPathComponent("clipboard.sqlite"))
        let now = Date()
        try store.record("弹出确认时显示", source: "", now: now, days: 7, limit: 200)
        let shownIDs = try store.items(snippets: false).map(\.id)
        try store.record("确认期间新复制", source: "", now: now.addingTimeInterval(1), days: 7, limit: 200)
        try store.clearHistory(recordIDs: shownIDs)
        XCTAssertEqual(try store.items(snippets: false).map(\.text), ["确认期间新复制"])
    }

    func testReportTestHostPermissionsWithoutPrompting() {
        print("Clipboard XCTest host. AX trusted=\(AXIsProcessTrusted()), event posting=\(CGPreflightPostEventAccess())")
    }
    
    func testDefaultSettingsKeepHistoryAndDirectPasteIndependent() {
        let domain = "shoubian.synthetic.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        ClipPref.register(defaults)
        XCTAssertFalse(defaults.bool(forKey: ClipPref.history))
        XCTAssertFalse(defaults.bool(forKey: ClipPref.paste))
        XCTAssertTrue(defaults.bool(forKey: ClipPref.moveToTop))
        XCTAssertEqual(defaults.integer(forKey: ClipPref.caretVisibleCount), ClipPref.defaultCaretVisibleCount)
        XCTAssertEqual(defaults.integer(forKey: ClipPref.days), 7)
        XCTAssertEqual(defaults.integer(forKey: ClipPref.limit), 200)
        defaults.set(true, forKey: ClipPref.history)
        XCTAssertFalse(defaults.bool(forKey: ClipPref.paste))
    }

    @MainActor
    func testMoveToTopAfterUsePreferenceReordersHistoryAndPersists() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = folder.appendingPathComponent("clips.sqlite")
        let domain = "shoubian.synthetic.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = ClipRepository(url: db)
        let base = Date(timeIntervalSince1970: 2_000_000_000)
        try store.record("第一条", source: "测试", now: base, days: 30, limit: 50)
        try store.record("第二条", source: "测试", now: base.addingTimeInterval(1), days: 30, limit: 50)
        try store.record("第三条", source: "测试", now: base.addingTimeInterval(2), days: 30, limit: 50)
        let controller = ClipboardController(defaults: defaults, pasteboard: board, database: db)
        defer { controller.shutdown() }
        controller.refresh()
        let loadDeadline = ContinuousClock.now + .seconds(3)
        while controller.history.count != 3 && ContinuousClock.now < loadDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(controller.history.map(\.text), ["第三条", "第二条", "第一条"])
        XCTAssertTrue(controller.moveToTopAfterUse)

        // 开启时，取用历史记录后立即置顶并持久化到数据库。
        let oldest = try XCTUnwrap(controller.history.last)
        controller.accept(oldest, copyOnly: true)
        XCTAssertEqual(controller.history.map(\.text), ["第一条", "第三条", "第二条"])
        let persistDeadline = ContinuousClock.now + .seconds(3)
        while (try ClipRepository(url: db).items(snippets: false).first?.text) != "第一条" && ContinuousClock.now < persistDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(try ClipRepository(url: db).items(snippets: false).map(\.text), ["第一条", "第三条", "第二条"])

        // 关闭时，取用历史记录不改变原有顺序。
        controller.setPreference(false, key: ClipPref.moveToTop)
        let lastAfterDisable = try XCTUnwrap(controller.history.last)
        let copied = await controller.copyToClipboard(lastAfterDisable)
        XCTAssertTrue(copied)
        XCTAssertEqual(controller.history.map(\.text), ["第一条", "第三条", "第二条"])
        XCTAssertEqual(try ClipRepository(url: db).items(snippets: false).map(\.text), ["第一条", "第三条", "第二条"])
    }

    @MainActor
    func testCaretPanelHeightFollowsConfiguredVisibleCountAndFullScreenPointerSpace() async throws {
        _ = NSApplication.shared
        let screen = ClipScreen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                visible: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                quartz: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let pointer = CGPoint(x: 720, y: 450)
        let anchor = try XCTUnwrap(ClipAnchor.resolve(caret: nil, selectionLength: nil, pointer: pointer, screens: [screen]))
        let tallFrame = anchor.panelFrame(height: 650)
        XCTAssertEqual(tallFrame.height, 650, accuracy: 1)
        XCTAssertTrue(screen.visible.contains(tallFrame))
        let arrow = CGRect(x: pointer.x, y: pointer.y - 22, width: 17, height: 22)
        XCTAssertFalse(tallFrame.intersects(arrow))

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = folder.appendingPathComponent("clips.sqlite")
        let domain = "shoubian.synthetic.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = ClipRepository(url: db)
        let start = Date()
        for index in 1...25 {
            try store.record("记录 \(index)", source: "测试", now: start.addingTimeInterval(Double(index)), days: 7, limit: 100)
        }
        let controller = ClipboardController(defaults: defaults, pasteboard: board, database: db)
        defer { controller.shutdown() }
        let trigger = ClipInvocation(app: nil, element: nil, range: nil, anchor: anchor, canTargetPaste: false)
        controller.show(invocation: trigger)
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "快捷剪贴板" && $0.isVisible })
        let deadline = ContinuousClock.now + .seconds(3)
        while controller.history.count != 25 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let defaultHeight = window.frame.height
        controller.setPreference(8, key: ClipPref.caretVisibleCount)
        let compactHeight = window.frame.height
        controller.setPreference(20, key: ClipPref.caretVisibleCount)
        let expandedHeight = window.frame.height
        XCTAssertGreaterThan(defaultHeight, compactHeight + 180)
        XCTAssertGreaterThan(expandedHeight, defaultHeight + 120)
    }

    @MainActor
    func testPreviewPanelSwitchesContentOnArrowKeysWithoutClosing() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = folder.appendingPathComponent("clips.sqlite")
        let domain = "shoubian.synthetic.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = ClipRepository(url: db)
        let base = Date()
        try store.record("第一条文本内容", source: "测试", now: base, days: 7, limit: 20)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 12,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let imageClip = try XCTUnwrap(ClipImage(data: png))
        try store.record(imageClip, source: "测试", now: base.addingTimeInterval(1), days: 7, limit: 20)
        try store.record("最新文本内容", source: "测试", now: base.addingTimeInterval(2), days: 7, limit: 20)

        let controller = ClipboardController(defaults: defaults, pasteboard: board, database: db)
        defer { controller.shutdown() }
        let screen = try XCTUnwrap(ClipScreen.connected.first)
        let anchor = ClipAnchor(rect: CGRect(x: screen.visible.midX, y: screen.visible.midY, width: 1, height: 16),
                                screen: screen, atCaret: true)
        controller.show(invocation: ClipInvocation(app: nil, element: nil, range: nil, anchor: anchor, canTargetPaste: false))
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "快捷剪贴板" && $0.isVisible })
        let table = try XCTUnwrap(window.contentView
            .flatMap { root -> NSTableView? in
                @MainActor func find(_ v: NSView) -> NSTableView? {
                    if let t = v as? NSTableView { return t }
                    return v.subviews.lazy.compactMap(find).first
                }
                return find(root)
            })
        let popup = try XCTUnwrap(table.delegate as? ClipPopup)
        let deadline = ContinuousClock.now + .seconds(3)
        while controller.history.count != 3 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        func key(_ code: UInt16, _ chars: String, in targetWindow: NSWindow) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: targetWindow.windowNumber, context: nil, characters: chars,
                charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code))
        }

        // 按空格打开第一条（最新文本）预览。
        XCTAssertTrue(popup.handle(try key(49, " ", in: window)))
        let preview = try XCTUnwrap(window.childWindows?.first as? ClipPreviewPanel)
        XCTAssertEqual(preview.title, "文本预览")
        XCTAssertEqual(preview.itemID, controller.history[0].id)

        // 预览打开状态下直接按 ↓ 切换到第 2 条（图片），预览窗口原地刷新不关闭。
        XCTAssertTrue(popup.handle(try key(125, "\u{f701}", in: preview)))
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(table.selectedRow, 1)
        XCTAssertEqual(preview.title, "图片预览")
        XCTAssertEqual(preview.itemID, controller.history[1].id)

        // 继续按 ↓ 切换到第 3 条（文本），预览再次同步切换。
        XCTAssertTrue(popup.handle(try key(125, "\u{f701}", in: preview)))
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(table.selectedRow, 2)
        XCTAssertEqual(preview.title, "文本预览")
        XCTAssertEqual(preview.itemID, controller.history[2].id)
        XCTAssertEqual((preview.initialFirstResponder as? NSTextView)?.string, "第一条文本内容")

        // 按 ↑ 切回图片预览。
        XCTAssertTrue(popup.handle(try key(126, "\u{f700}", in: preview)))
        XCTAssertEqual(table.selectedRow, 1)
        XCTAssertEqual(preview.title, "图片预览")
        XCTAssertEqual(preview.itemID, controller.history[1].id)
    }

    func testLegacyPreferencesMigrationCopiesClipboardSettingsWithoutOverwritingNewKeys() throws {
        let legacyDomain = "shoubian.legacy.source.\(UUID().uuidString)"
        let targetDomain = "shoubian.legacy.target.\(UUID().uuidString)"
        let target = try XCTUnwrap(UserDefaults(suiteName: targetDomain))
        defer {
            target.removePersistentDomain(forName: legacyDomain)
            target.removePersistentDomain(forName: targetDomain)
        }
        target.setPersistentDomain([
            ClipPref.history: true,
            ClipPref.paste: true,
            ClipPref.presentation: ClipPresentation.shelf.rawValue,
            ClipPref.edge: ClipPanelEdge.bottom.rawValue,
            "recording.saveFolder": "/tmp/recordings",
            "NSWindow Frame Settings": "0 0 100 100",
            "AppleLanguages": ["zh-Hans"]
        ], forName: legacyDomain)
        // 新域已显式保存的键不应被旧域覆盖；仅注册的默认值则应允许迁入旧值。
        target.set(ClipPresentation.caret.rawValue, forKey: ClipPref.presentation)
        ClipPref.register(target)

        let migrated = LegacyPreferencesMigration.migrateIfNeeded(
            target: target,
            targetDomain: targetDomain,
            sourceDomain: legacyDomain
        )
        XCTAssertEqual(migrated, 4)
        XCTAssertTrue(target.bool(forKey: ClipPref.history))
        XCTAssertTrue(target.bool(forKey: ClipPref.paste))
        XCTAssertEqual(target.string(forKey: ClipPref.edge), ClipPanelEdge.bottom.rawValue)
        XCTAssertEqual(target.string(forKey: ClipPref.presentation), ClipPresentation.caret.rawValue)
        XCTAssertEqual(target.string(forKey: "recording.saveFolder"), "/tmp/recordings")
        let persisted = try XCTUnwrap(target.persistentDomain(forName: targetDomain))
        XCTAssertNil(persisted["NSWindow Frame Settings"])
        XCTAssertNil(persisted["AppleLanguages"])

        // 再次调用应保持幂等，不再覆盖用户后续手动关闭的设置。
        target.set(false, forKey: ClipPref.history)
        XCTAssertEqual(
            LegacyPreferencesMigration.migrateIfNeeded(target: target, targetDomain: targetDomain, sourceDomain: legacyDomain),
            0
        )
        XCTAssertFalse(target.bool(forKey: ClipPref.history))
    }

    @MainActor
    func testShowRecoversStaleSuspendAndCapturesLatestCopyImmediately() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = folder.appendingPathComponent("clips.sqlite")
        let domain = "shoubian.resume.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        defaults.set(true, forKey: ClipPref.history)
        let controller = ClipboardController(defaults: defaults, pasteboard: board, database: db)
        defer { controller.shutdown() }

        // 模拟休眠与息屏同时挂起，但仅收到一次 didWake 通知时仍应恢复监听。
        controller.suspend("sleep", value: true)
        controller.suspend("display", value: true)
        controller.suspend("lock", value: true)
        controller.suspend("sleep", value: false)

        board.clearContents()
        board.setString("唤醒后立刻复制的内容", forType: .string)
        let screen = try XCTUnwrap(ClipScreen.connected.first)
        let anchor = ClipAnchor(rect: CGRect(x: screen.visible.midX, y: screen.visible.midY, width: 1, height: 16),
                                screen: screen, atCaret: true)
        controller.show(invocation: ClipInvocation(app: nil, element: nil, range: nil, anchor: anchor, canTargetPaste: false))

        let deadline = ContinuousClock.now + .seconds(3)
        while controller.history.first?.text != "唤醒后立刻复制的内容" && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(controller.history.first?.text, "唤醒后立刻复制的内容")
    }

    @MainActor
    func testSlimScrollerLeavesOtherWindowsAndNativeViewsUntouched() async {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 240),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let native = NSScrollView()
        native.hasVerticalScroller = true
        native.scrollerStyle = .legacy
        let original = native.verticalScroller
        let custom = NSScrollView()
        custom.hasVerticalScroller = true
        HandworkSlimScrollInstaller.apply(to: custom)
        let installed = custom.verticalScroller
        HandworkSlimScrollInstaller.apply(to: custom)
        window.contentView?.addSubview(NSView())
        window.contentView?.addSubview(native)
        window.contentView?.addSubview(custom)
        XCTAssertTrue(custom.verticalScroller === installed)
        XCTAssertTrue(native.verticalScroller === original)
        XCTAssertEqual(native.scrollerStyle, .legacy)
        XCTAssertFalse(NSView.instancesRespond(to: NSSelectorFromString("handwork_viewDidMoveToWindow")))
    }

    @MainActor
    func testCaretPanelHonorsConfiguredWidthMaxHeightSnippetFilterAndSlimScroller() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = folder.appendingPathComponent("clips.sqlite")
        let domain = "shoubian.caret.custom.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        defer {
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = ClipRepository(url: db)
        let start = Date()
        for index in 1...25 {
            try store.record("条目 \(index)", source: "测试", now: start.addingTimeInterval(Double(index)), days: 7, limit: 100)
        }
        let controller = ClipboardController(defaults: defaults, pasteboard: board, database: db)
        defer { controller.shutdown() }
        let screen = ClipScreen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                visible: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                quartz: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let anchor = try XCTUnwrap(ClipAnchor.resolve(caret: nil, selectionLength: nil, pointer: CGPoint(x: 720, y: 450), screens: [screen]))
        controller.show(invocation: ClipInvocation(app: nil, element: nil, range: nil, anchor: anchor, canTargetPaste: false))
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "快捷剪贴板" && $0.isVisible })
        let deadline = ContinuousClock.now + .seconds(3)
        while controller.history.count != 25 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        // 验证自定义默认宽度与最大高度立即作用于跟随输入框面板。
        controller.setPreference(500, key: ClipPref.caretWidth)
        controller.setPreference(420, key: ClipPref.caretMaxHeight)
        XCTAssertEqual(window.frame.width, 500, accuracy: 1)
        XCTAssertLessThanOrEqual(window.frame.height, 420.5)

        // 验证片段筛选样式可在顶部标签与侧边图标之间切换。
        XCTAssertEqual(controller.snippetFilterStyle, .topTabs)
        controller.setPreference(ClipSnippetFilterStyle.sideIcons.rawValue, key: ClipPref.snippetFilterStyle)
        XCTAssertEqual(controller.snippetFilterStyle, .sideIcons)
        XCTAssertEqual(SnippetGroupIcon.symbol(for: "AI相关"), "sparkles")
        XCTAssertEqual(SnippetGroupIcon.symbol(for: "密码相关"), "key-round")
        XCTAssertEqual(SnippetGroupIcon.symbol(for: "服务器命令相关"), "terminal")
        XCTAssertTrue(Lucide.contains(SnippetGroupIcon.symbol(for: "密码相关")))
        XCTAssertTrue(Lucide.contains(SnippetGroupIcon.symbol(for: "服务器命令相关")))

        // 验证纤细滚动条安装器将滚动视图设为悬浮无轨细条。
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        scroll.hasVerticalScroller = true
        HandworkSlimScrollInstaller.apply(to: scroll)
        XCTAssertEqual(scroll.scrollerStyle, .overlay)
        XCTAssertTrue(scroll.verticalScroller is HandworkSlimScroller)
        XCTAssertEqual(HandworkSlimScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay), 8)
    }
}
