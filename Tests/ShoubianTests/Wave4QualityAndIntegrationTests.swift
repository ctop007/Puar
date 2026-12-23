import AppKit
import SQLite3
import SwiftUI
import XCTest
@testable import Shoubian

final class Wave4QualityAndIntegrationTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func preferences() throws -> UserDefaults {
        let name = "Puar 测试." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    @MainActor func testPaletteResolvesExpectedOpaqueSRGBAndReadableTextInBothAppearances() throws {
        let colors: [(NSColor, UInt32, UInt32)] = [
            (HandworkStyle.nsAccent, 0x0B8762, 0x22B588),
            (HandworkStyle.nsCanvas, 0xF4F5F3, 0x161918),
            (HandworkStyle.nsSurface, 0xFFFFFF, 0x1F2422),
            (HandworkStyle.nsTextPrimary, 0x181C1A, 0xEEF2F0)
        ]
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            func rgb(_ color: NSColor) throws -> NSColor {
                var resolved: NSColor?
                appearance.performAsCurrentDrawingAppearance { resolved = color.usingColorSpace(.sRGB) }
                let result = try XCTUnwrap(resolved)
                for channel in [result.redComponent, result.greenComponent, result.blueComponent] {
                    XCTAssertTrue(channel.isFinite && (0...1).contains(channel))
                }
                XCTAssertEqual(result.alphaComponent, 1, accuracy: 0.0001)
                return result
            }
            func luminance(_ color: NSColor) throws -> Double {
                let value = try rgb(color)
                func linear(_ channel: CGFloat) -> Double {
                    channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * linear(value.redComponent) + 0.7152 * linear(value.greenComponent)
                    + 0.0722 * linear(value.blueComponent)
            }
            for (color, light, dark) in colors {
                let value = try rgb(color)
                let hex = name == .aqua ? light : dark
                for (actual, shift) in [(value.redComponent, 16), (value.greenComponent, 8), (value.blueComponent, 0)] {
                    XCTAssertEqual(actual, CGFloat((hex >> shift) & 255) / 255, accuracy: 0.001)
                }
            }
            for (text, background) in [(HandworkStyle.nsTextPrimary, HandworkStyle.nsCanvas),
                                       (HandworkStyle.nsTextSecondary, HandworkStyle.nsSurface),
                                       (HandworkStyle.nsInkAccent, HandworkStyle.nsSoftAccent)] {
                let a = try luminance(text), b = try luminance(background)
                XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5, name.rawValue)
            }
        }
    }

    func testDeleteHistoryIsIsolatedFromSnippetsAndRemainsIdempotentAfterReopening() throws {
        let url = try temporaryDirectory().appendingPathComponent("剪贴板.sqlite")
        let store = ClipRepository(url: url)
        let missing = UUID()
        try store.deleteHistory(missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let now = Date()
        try store.record("留下", source: "测试", now: now, days: 7, limit: 10)
        try store.record("相同文字", source: "测试", now: now.addingTimeInterval(1), days: 7, limit: 10)
        let history = try store.items(snippets: false)
        XCTAssertEqual(history.map(\.text), ["相同文字", "留下"])
        let target = try XCTUnwrap(history.first)
        let snippet = try store.saveSnippet(text: target.text, name: "常用名字", group: "常用组")
        let snippets = try store.items(snippets: true)
        for id in [target.id, target.id, snippet, missing] { try store.deleteHistory(id) }
        let reopened = ClipRepository(url: url)
        XCTAssertEqual(try reopened.items(snippets: false), Array(history.dropFirst()))
        XCTAssertEqual(try reopened.items(snippets: true), snippets)
    }

    @MainActor private func drainBrightnessWrite() async {
        await withCheckedContinuation { done in
            BrightnessHardware.queue.async { DispatchQueue.main.async { done.resume() } }
        }
    }

    @MainActor func testSyncIsOptInAndClampsAllControllableDisplaysToTheirSharedRange() async {
        _ = NSApplication.shared
        let hardware = BrightnessRow(id: 1, uuid: nil, name: "背光")
        let other = BrightnessRow(
            id: 2,
            uuid: nil,
            name: "第二屏",
            colorTable: { _, _ in false },
            restoreColorTable: { _ in },
            softwareFrame: { _ in CGRect(x: -100_000, y: -100_000, width: 2, height: 2) }
        )
        let offline = BrightnessRow(id: 3, uuid: nil, name: "不可调", allowsSoftwareDimming: false)
        hardware.configure((.init { $0 }, 0.7))
        other.configure((.init { $0 }, 0.6))
        offline.configure(nil)
        let model = DisplayBrightness(rows: [hardware, other, offline])
        defer { model.stop() }

        XCTAssertFalse(model.syncEnabled)
        XCTAssertEqual(model.controllableCount, 2)
        XCTAssertEqual(model.synchronizedRange, 0...1)
        model.set(-1, for: hardware)
        await drainBrightnessWrite()
        XCTAssertEqual(hardware.value, 0)
        XCTAssertEqual(other.value, 0.6)
        model.syncEnabled = true
        model.set(0.55, for: hardware)
        await drainBrightnessWrite()
        XCTAssertEqual([hardware.value, other.value], [0.55, 0.55])
        model.setAll(-1)
        await drainBrightnessWrite()
        XCTAssertEqual([hardware.value, other.value], [0, 0])

        other.configure(nil)
        XCTAssertEqual(other.adjustmentRange, 0...1)
        XCTAssertEqual(model.synchronizedRange, 0...1)
        model.setAll(0)
        await drainBrightnessWrite()
        XCTAssertEqual([hardware.value, other.value], [0, 0])
        let revisions = model.rows.map(\.revision)
        for value in [Double.nan, .infinity, -.infinity, 0] { model.setAll(value) }
        XCTAssertEqual(model.rows.map(\.revision), revisions)
        model.setAll(2)
        await drainBrightnessWrite()
        XCTAssertEqual([hardware.value, other.value], [1, 1])
        XCTAssertEqual(offline.revision, 0)
    }

    @MainActor func testDisconnectCancelsQueuedWritesAndIgnoresACompletedOldReadback() async {
        let row = BrightnessRow(id: 4, uuid: nil, name: "可重新连接", allowsSoftwareDimming: false)
        row.configure((.init { _ in XCTFail("断开后不应执行排队的硬件写入"); return nil }, 0.6))
        BrightnessHardware.queue.suspend()
        row.set(0.2)
        row.disconnect()
        BrightnessHardware.queue.resume()
        await drainBrightnessWrite()

        row.configure((.init { _ in nil }, 0.5))
        row.set(0.3)
        // 硬件已经返回，主线程还没有处理这次读回。
        BrightnessHardware.queue.sync {}
        row.disconnect()
        row.configure((.init { $0 }, 0.8))
        await drainBrightnessWrite()
        XCTAssertEqual(row.mode, .hardware)
        XCTAssertEqual(row.value, 0.8)
        XCTAssertFalse(row.failed)
        row.set(0.9)
        await drainBrightnessWrite()
        XCTAssertEqual(row.value, 0.9)
    }

    @MainActor func testRemovingSubscriptionPreservesOtherSourcesAndBothQueueOrders() async throws {
        func source(_ title: String) throws -> RelaySource {
            let nodes = [1, 2].map { ["name": "\(title)\($0)", "type": "http", "server": "node.invalid", "port": 8000] as [String: Any] }
            return try RelayImport.parse(JSONSerialization.data(withJSONObject: ["proxies": nodes]),
                                         source: UUID(), address: nil, name: title)
        }
        let a = try source("甲"), b = try source("乙"), c = try source("丙")
        var saves = [RelayLibrary]()
        var failSave = false
        let model = ProxyController(defaults: try preferences(), sessionsRoot: try temporaryDirectory(), saveLibrary: { library in
            if failSave { throw CocoaError(.fileWriteOutOfSpace) }
            saves.append(library)
        })
        defer { model.shutdown() }
        model.corePath = ""
        for entry in [a, b, c] { await model.accept(entry) }
        let aIDs = a.nodes.map(\.id), bIDs = b.nodes.map(\.id), cIDs = c.nodes.map(\.id)
        let queue = [cIDs[0], bIDs[1], aIDs[0], bIDs[0], cIDs[1], aIDs[1]]
        let draft = [bIDs[0], aIDs[1], cIDs[1], bIDs[1], cIDs[0]]
        model.changeQueue(queue)
        model.draftQueue = draft
        failSave = true
        await model.removeSource(b)
        XCTAssertEqual(model.library.queue, queue)
        XCTAssertEqual(model.draftQueue, draft)
        XCTAssertEqual(model.library.sources.map(\.id), [a.id, b.id, c.id])
        failSave = false
        await model.removeSource(b)
        XCTAssertEqual(model.library.sources.map(\.id), [a.id, c.id])
        XCTAssertEqual(model.library.queue, [cIDs[0], aIDs[0], cIDs[1], aIDs[1]])
        XCTAssertEqual(model.draftQueue, [aIDs[1], cIDs[1], cIDs[0]])
        XCTAssertEqual(saves.last?.queue, model.library.queue)
        XCTAssertEqual(saves.last?.nodes, a.nodes + c.nodes)
        let count = saves.count
        await model.removeSource(b)
        XCTAssertEqual(saves.count, count)
    }

    @MainActor func testClosingAndShuttingDownProxyCancelTheActualTransfer() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldSubscription.self]
        let model = ProxyController(defaults: try preferences(), subscriptionConfiguration: configuration,
                                    saveLibrary: { _ in XCTFail("取消的请求不应写入订阅库") })
        defer { model.shutdown() }
        for terminating in [false, true] {
            let url = URL(string: "https://subscription.invalid/" + UUID().uuidString)!
            model.address = url.absoluteString
            let began = expectation(forNotification: HeldSubscription.began, object: nil) { $0.object as? URL == url }
            let ended = expectation(forNotification: HeldSubscription.ended, object: nil) { $0.object as? URL == url }
            model.fetch()
            await fulfillment(of: [began], timeout: 3)
            XCTAssertTrue(model.syncing)
            if terminating { model.shutdown() } else { model.closeWindow() }
            XCTAssertFalse(model.syncing)
            await fulfillment(of: [ended], timeout: 3)
            XCTAssertNil(model.preview)
            XCTAssertTrue(model.logs.isEmpty)
        }
    }

    @MainActor func testPinsCopySelectedBitmapAndCleanUpVisibleHiddenAndCollapsedWindows() throws {
        _ = NSApplication.shared
        let defaults = try preferences()
        let board = NSPasteboard.withUniqueName()
        let pins = PinCollection(pasteboard: board, defaults: defaults)
        defer { pins.shutdown(); board.releaseGlobally() }
        let screen = try XCTUnwrap(NSScreen.main)
        var copies = 0
        pins.didCopy = { copies += 1 }
        for width in [36, 64, 48] {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(gray: 0.4, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: 24))
            pins.add(RegionSnapshot(image: try XCTUnwrap(context.makeImage()), frame: CGRect(
                x: screen.visibleFrame.midX, y: screen.visibleFrame.midY, width: CGFloat(width), height: 24)))
        }
        XCTAssertEqual(pins.pins.count, 3)
        let first = pins.pins[0], second = pins.pins[1], third = pins.pins[2]
        let shadows = pins.pins.compactMap { $0.window.childWindows?.first }
        XCTAssertEqual(shadows.count, 3)
        XCTAssertTrue(pins.copy(second))
        XCTAssertEqual(board.data(forType: .png), try CapturePNG.encode(second.bitmap))
        XCTAssertNotNil(board.data(forType: .tiff))
        XCTAssertEqual(copies, 1)
        third.collapse()
        pins.setAllHidden(true)
        XCTAssertTrue(pins.hasHiddenPins)
        XCTAssertTrue(pins.pins.allSatisfy { $0.hidden && !$0.window.isVisible })
        pins.setAllHidden(false)
        XCTAssertFalse(pins.hasHiddenPins)
        XCTAssertTrue(first.window.isVisible && second.window.isVisible)
        XCTAssertTrue(third.collapsed && !third.window.isVisible)
        first.close()
        XCTAssertEqual(pins.pins.map(\.id), [second.id, third.id])
        pins.setAllHidden(true)
        pins.shutdown()
        pins.shutdown()
        XCTAssertTrue(pins.pins.isEmpty)
        XCTAssertTrue([first, second, third].allSatisfy { !$0.window.isVisible })
        XCTAssertTrue(shadows.allSatisfy { !$0.isVisible && $0.parent == nil })
    }

    @MainActor func testClipboardShutdownReleasesSettingsAndEditorReferences() async throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let defaults = try preferences(), root = try temporaryDirectory()
        defaults.set(false, forKey: ClipPref.history)
        weak var released: ClipboardController?
        autoreleasepool {
            let controller = ClipboardController(defaults: defaults, pasteboard: board, database: root.appendingPathComponent("测试.sqlite"))
            released = controller
            let previous = Set(NSApp.windows.map(ObjectIdentifier.init))
            controller.showSettings()
            controller.edit(nil)
            let windows = NSApp.windows.filter { !previous.contains(ObjectIdentifier($0)) && ["新建片段", "剪贴板设置"].contains($0.title) }
            XCTAssertEqual(windows.count, 2)
            controller.shutdown()
            XCTAssertTrue(windows.allSatisfy { !$0.isVisible && $0.contentView == nil })
        }
        for _ in 0..<100 where released != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(released)
    }

    @MainActor func testReopeningAnOrderedOutMenuRetiresThePreviousPanel() throws {
        _ = NSApplication.shared
        let desk = OrganizerController(database: try temporaryDirectory().appendingPathComponent("面板.sqlite"))
        let app = AppDelegate(organizer: desk)
        let menu = MenuPanel(defaults: try preferences())
        menu.app = app
        defer { menu.close(restore: false); app.shortcuts.shutdown() }
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        func visiblePanel() throws -> ToolboxPanel {
            try XCTUnwrap(NSApp.windows.compactMap { $0 as? ToolboxPanel }.first {
                !existing.contains(ObjectIdentifier($0)) && $0.isVisible
            })
        }
        menu.toggle(nil)
        let first = try visiblePanel()
        first.orderOut(nil)
        menu.toggle(nil)
        let second = try visiblePanel()
        XCTAssertFalse(first === second)
        XCTAssertNil(first.contentView)
        menu.close(restore: false)
        XCTAssertNil(second.contentView)
    }

    @MainActor func testRecordingTerminationReleasesSetupAndIgnoresLatePickerReply() async throws {
        _ = NSApplication.shared
        let root = try temporaryDirectory()
        let model = RecordingController(root: root, downloads: root, preferences: try preferences())
        var reply: ((NSScreen?, CGRect?) -> Void)?
        model.chooseRegion = { reply = $0 }
        weak var released: NSObject?
        do {
            let owner = NSObject()
            released = owner
            model.configureRecording(audio: false) { [owner] in
                _ = owner
                XCTFail("退出后不应恢复旧窗口")
            }
        }
        XCTAssertNotNil(released)
        XCTAssertNotNil(reply)
        await withCheckedContinuation { done in model.stopForTermination { done.resume() } }
        reply?(try XCTUnwrap(NSScreen.main), CGRect(x: 0, y: 0, width: 50, height: 30))
        XCTAssertNil(released)
        XCTAssertNil(model.region)
        XCTAssertEqual(model.stage, .setup)
        XCTAssertFalse(model.working)
    }

    @MainActor func testRecordingTerminationCancelsWindowLookupAndDiscardsItsLateError() async throws {
        let root = try temporaryDirectory()
        let model = RecordingController(root: root, downloads: root, preferences: try preferences())
        let began = expectation(description: "窗口列表请求已发出")
        let cancelled = expectation(description: "窗口列表请求收到取消")
        model.mode = .window
        model.loadWindows(ifPermitted: { true }) {
            began.fulfill()
            do { try await Task.sleep(for: .seconds(10)) }
            catch { cancelled.fulfill(); throw error }
            return []
        }
        await fulfillment(of: [began], timeout: 3)
        XCTAssertTrue(model.working)
        await withCheckedContinuation { done in model.stopForTermination { done.resume() } }
        await fulfillment(of: [cancelled], timeout: 3)
        XCTAssertFalse(model.working)
        XCTAssertNil(model.message)
        model.loadWindows(ifPermitted: { XCTFail("退出后不应再次请求权限"); return false }) { [] }
    }

    func testDuplicateStoredOrganizerIDsReportReadErrorWithoutOverwritingData() throws {
        let url = try temporaryDirectory().appendingPathComponent("笔记.sqlite")
        let store = try OrganizerStore(url: url)
        let original = DeskItem(kind: .note, title: "原始记录")
        try store.save(original)
        var db: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil)
        defer { sqlite3_close(db) }
        XCTAssertEqual(status, SQLITE_OK)
        let duplicate = "INSERT INTO records SELECT '另一行', payload FROM records"
        XCTAssertEqual(sqlite3_exec(db, duplicate, nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try store.preview(DeskArchive(items: [original]))) { XCTAssertTrue($0 is DeskError) }
        XCTAssertEqual(try store.items(id: original.id), [original])
        XCTAssertEqual(sqlite3_exec(db, "DELETE FROM records WHERE id='另一行'", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(try store.items(), [original])
    }

    @MainActor func testReadingViewPreservesCodeWhitespaceAndAlignsMarkdownColumns() async throws {
        _ = NSApplication.shared
        let code = "if ready {\n    begin()\n\n        finish()\n}"
        let markdown = """
        ~~~swift
        \(code)
        ~~~

        | 左列 | 中列 | 右列 |
        | :--- | :---: | ---: |
        | 一左 | 一中 | 一右 |
        | 左侧较长内容 | 中间较长内容 | 右侧较长内容 |
        """
        let item = DeskItem(kind: .note, title: "阅读排版", body: markdown)
        let host = NSHostingView(rootView: DeskReadingView(item: item).environment(\.layoutDirection, .leftToRight))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 320), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        // 可选取文字的原生视图同时提供实际文本和排版后的边框，离屏即可检查。
        func textFrames() -> [String: CGRect] {
            var result = [String: CGRect]()
            func visit(_ view: NSView) {
                if let text = view.accessibilityValue() as? String {
                    result[text] = host.convert(view.bounds, from: view)
                }
                view.subviews.forEach(visit)
            }
            visit(host)
            return result
        }
        var frames = [String: CGRect]()
        for _ in 0..<80 {
            host.layoutSubtreeIfNeeded()
            frames = textFrames()
            if frames[code] != nil && frames["右侧较长内容"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(frames[code], "代码行、空行和缩进应与正文一致")
        func bounds(_ text: String) throws -> CGRect {
            try XCTUnwrap(frames[text], "未显示表格文字「\(text)」")
        }
        let left = try bounds("一左"), center = try bounds("一中"), right = try bounds("一右")
        let wideLeft = try bounds("左侧较长内容"), wideCenter = try bounds("中间较长内容"), wideRight = try bounds("右侧较长内容")
        XCTAssertGreaterThan(wideLeft.width, left.width)
        XCTAssertGreaterThan(wideCenter.width, center.width)
        XCTAssertGreaterThan(wideRight.width, right.width)
        XCTAssertLessThan(left.maxX, center.minX)
        XCTAssertLessThan(center.maxX, right.minX)
        XCTAssertEqual(left.minX, wideLeft.minX, accuracy: 1)
        XCTAssertEqual(center.midX, wideCenter.midX, accuracy: 1)
        XCTAssertEqual(right.maxX, wideRight.maxX, accuracy: 1)
    }

    func testSwiftSourcesHaveNoEnglishOnlyComments() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [root.appendingPathComponent("script/verify_swift_comments.sh").path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "源码注释检查未通过")
    }
}

private final class HeldSubscription: URLProtocol {
    static let began = Notification.Name("测试订阅请求开始")
    static let ended = Notification.Name("测试订阅请求结束")
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { NotificationCenter.default.post(name: Self.began, object: request.url) }
    override func stopLoading() { NotificationCenter.default.post(name: Self.ended, object: request.url) }
}
