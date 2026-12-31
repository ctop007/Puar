import AppKit
import XCTest
@testable import FinderMenuKit
@testable import Shoubian

final class MenuInteractionTests: XCTestCase {
    func testMenuShowsCurrentNodeBeyondFirstPageWithoutReorderingTheQueue() {
        var library = RelayLibrary()
        let nodes = (1...10).map { RelayNode(id: String($0), name: "Studio 东京 \($0)", kind: "http", config: Data()) }
        library.sources = [RelaySource(id: UUID(), name: "测试", nodes: nodes, rules: [], updated: Date())]
        library.queue = ["1", "2", "3", "4", "5", "6", "7", "7", "8", "9", "missing"]
        let queue = MenuNodeList(library)
        XCTAssertEqual(queue.entries.map(\.id), (1...9).map(String.init))
        XCTAssertEqual(queue.preview(current: "7").map(\.id), ["1", "2", "7"])
        XCTAssertEqual(queue.preview(current: "10").map(\.id), ["1", "2", "3"])
        XCTAssertEqual(queue.preview(current: nil).map(\.id), ["1", "2", "3"])
        XCTAssertEqual(queue.matching("  东京   studio   7  ").map(\.id), ["7"])
        XCTAssertTrue(queue.matching("上海").isEmpty)
        XCTAssertEqual(queue.matching(" "), queue.entries)
        XCTAssertEqual(library.queue[2], "3")
    }

    @MainActor func testEscClearsNodeFilterBeforeReturningToCommandResults() {
        let menu = MenuPanel()
        menu.begin("搜索")
        menu.query = "代理"
        menu.begin("网络代理")
        menu.nodeQuery = "东京"
        menu.handleEscapeKey()
        XCTAssertTrue(menu.nodeQuery.isEmpty)
        XCTAssertEqual(menu.editing, "网络代理")
        menu.handleEscapeKey()
        XCTAssertEqual(menu.editing, "搜索")
        XCTAssertEqual(menu.query, "代理")
        menu.begin("网络代理")
        menu.nodeQuery = "未完成的过滤"
        menu.close(restore: false)
        XCTAssertTrue(menu.nodeQuery.isEmpty)
    }

    @MainActor func testStatusItemKeepsTheTimerWidthAndExposesItsState() throws {
        _ = NSApplication.shared
        let item = NSStatusBar.system.statusItem(withLength: 0)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)
        MenuBarIcon.update(button, recording: true, paused: false, label: "录制 11:11", showsName: false)
        let width = button.intrinsicContentSize.width
        MenuBarIcon.update(button, recording: true, paused: true, label: "已暂停 28:58", showsName: false,
                           relayRates: .init(upload: 3_400, download: 6_100))
        XCTAssertEqual(button.intrinsicContentSize.width, width, accuracy: 1)
        XCTAssertEqual(button.title, " 28:58")
        XCTAssertEqual(button.accessibilityValue() as? String, "已暂停 28:58")
        MenuBarIcon.update(button, recording: false, paused: false, label: "", showsName: false)
        XCTAssertTrue(button.image === MenuBarIcon.paper)
        XCTAssertEqual(button.imagePosition, .imageOnly)
        XCTAssertEqual(button.title, "")
        XCTAssertEqual(button.toolTip, PuarBrand.name)
    }

    @MainActor func testStatusItemKeepsBothRateRowsAtAFixedWidth() throws {
        _ = NSApplication.shared
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)
        let samples: [(Double, Double, String)] = [
            (0, 0, "↑ 0 B/s  ↓ 0 B/s"),
            (3_400, 6_100, "↑ 3.4 K/s  ↓ 6.1 K/s"),
            (128_000, 9_800_000, "↑ 128 K/s  ↓ 9.8 M/s"),
            (999_000_000, 999_000, "↑ 999 M/s  ↓ 999 K/s"),
            (12_400_000, 1_200_000_000, "↑ 12.4 M/s  ↓ 1.2 G/s"),
            (999_600, 99_960_000, "↑ 1.0 M/s  ↓ 100 M/s"),
            (99_900_000, 1_000_000_000_000, "↑ 99.9 M/s  ↓ >999 G/s")
        ]
        func checkRates(showsName: Bool) throws -> CGFloat {
            var imageWidths = Set<CGFloat>(), buttonWidths = Set<CGFloat>()
            for (upload, download, expected) in samples {
                MenuBarIcon.update(button, recording: false, paused: false, label: "", showsName: showsName,
                                   relayRates: .init(upload: upload, download: download))
                let image = try XCTUnwrap(button.image)
                XCTAssertTrue(image.isTemplate)
                XCTAssertEqual(image.size.height, 18)
                XCTAssertEqual(button.imagePosition, .imageOnly)
                XCTAssertEqual(button.title, "")
                XCTAssertEqual(button.accessibilityValue() as? String, expected)
                XCTAssertEqual(button.toolTip, "\(PuarBrand.name) · \(expected)")
                imageWidths.insert(image.size.width)
                buttonWidths.insert(button.intrinsicContentSize.width)
            }
            XCTAssertEqual(imageWidths.count, 1)
            XCTAssertEqual(buttonWidths.count, 1)
            return try XCTUnwrap(imageWidths.first)
        }
        let plainWidth = try checkRates(showsName: false)
        XCTAssertGreaterThan(try checkRates(showsName: true), plainWidth)
        MenuBarIcon.update(button, recording: false, paused: false, label: "", showsName: true)
        XCTAssertTrue(button.image === MenuBarIcon.paper)
        XCTAssertEqual(button.title, " " + PuarBrand.name)
    }

    @MainActor func testTabAndSearchChangesResizeTheSameAnchoredPanelBeforeDisplay() async throws {
        _ = NSApplication.shared
        let app = AppDelegate()
        let suite = "shoubian.menu.tabs." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let menu = MenuPanel(defaults: defaults)
        defer {
            menu.close(restore: false)
            app.brightness.stop()
            app.shortcuts.shutdown()
            defaults.removePersistentDomain(forName: suite)
        }
        let area = CGRect(x: 0, y: 0, width: 960, height: 900)
        let panel = menu.prepare(app: app, desk: app.organizer,
                                 anchor: CGRect(x: 400, y: 900, width: 20, height: 0), area: area)
        let scroll = try XCTUnwrap(panel.contentView as? NSScrollView)
        let host = try XCTUnwrap(scroll.documentView)
        try await Task.sleep(for: .milliseconds(100))
        func checkLayout(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(panel.contentView === scroll && scroll.documentView === host, file: file, line: line)
            XCTAssertEqual(panel.frame.maxY, area.maxY, accuracy: 1, file: file, line: line)
            XCTAssertEqual(panel.frame.height, ceil(host.fittingSize.height), accuracy: 1, file: file, line: line)
            XCTAssertEqual(host.frame.height, panel.frame.height, accuracy: 1, file: file, line: line)
        }
        for _ in 0..<3 {
            menu.selectTab(.toolbox)
            checkLayout()
            let toolboxHeight = panel.frame.height
            menu.selectTab(.transfer)
            checkLayout()
            let transferHeight = panel.frame.height
            menu.begin("搜索")
            checkLayout()
            menu.escape()
            checkLayout()
            XCTAssertEqual(panel.frame.height, transferHeight, accuracy: 1)
            menu.selectTab(.toolbox)
            checkLayout()
            XCTAssertEqual(panel.frame.height, toolboxHeight, accuracy: 1)
        }
    }

    @MainActor func testKeyboardSelectionScrollsResultsInsideThePanel() async throws {
        _ = NSApplication.shared
        let app = AppDelegate()
        let menu = MenuPanel()
        defer { menu.close(restore: false); app.shortcuts.shutdown() }
        menu.begin("搜索")
        let area = CGRect(x: 0, y: 0, width: 700, height: 425)
        let panel = menu.prepare(app: app, desk: app.organizer,
                                 anchor: CGRect(x: 300, y: 425, width: 20, height: 16), area: area)
        let outer = try XCTUnwrap(panel.contentView as? NSScrollView)
        func settle() async throws {
            for _ in 0..<5 {
                outer.layoutSubtreeIfNeeded()
                outer.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(18))
            }
        }
        func nestedScrollView(_ view: NSView) -> NSScrollView? {
            for child in view.subviews {
                if let scroll = child as? NSScrollView { return scroll }
                if let scroll = nestedScrollView(child) { return scroll }
            }
            return nil
        }
        try await settle()
        let results = try XCTUnwrap(nestedScrollView(outer))
        XCTAssertGreaterThan(try XCTUnwrap(results.documentView).frame.height, results.contentSize.height)
        let original = results.documentVisibleRect.minY
        menu.moveSearch(9, count: 10)
        try await settle()
        XCTAssertGreaterThan(abs(results.documentVisibleRect.minY - original), 30)
        XCTAssertEqual(outer.documentVisibleRect.minY, 0, accuracy: 1)
        XCTAssertFalse(panel.isVisible)
    }

    func testCommandsMatchUserFacingActionAndWindowNames() {
        for (command, query) in [(MenuCommand.quickTask, "新建 待办"), (.workspace, "工作台"),
                                 (.settings, "偏好设置"), (.tool(.regionOCR), "ocr"),
                                 (.tool(.window(.left)), "窗口 半屏")] {
            XCTAssertTrue(command.matches(query.split(separator: " ")), query)
        }
        XCTAssertFalse(MenuCommand.quickTask.matches(["笔记"]))
    }

    @MainActor func testReturningFromWindowLayoutsRestoresSearchAndUnsentTask() {
        let menu = MenuPanel()
        menu.begin("待办")
        menu.quick = "给纸样确认尺寸"
        menu.begin("搜索")
        menu.query = "显示"
        menu.moveSearch(1, count: 3)
        menu.begin("窗口管理")

        XCTAssertEqual(menu.backLabel, "返回搜索")
        menu.escape()
        XCTAssertEqual(menu.editing, "搜索")
        XCTAssertEqual(menu.query, "显示")
        XCTAssertEqual(menu.searchIndex, 1)

        menu.escape()
        XCTAssertEqual(menu.editing, "待办")
        XCTAssertEqual(menu.quick, "给纸样确认尺寸")
        menu.escape()
        XCTAssertNil(menu.editing)
        XCTAssertTrue(menu.quick.isEmpty)
    }

    @MainActor func testDismissPreservesTaskDraftAndResetsSearchSelectionImmediately() {
        let menu = MenuPanel()
        menu.begin("待办")
        menu.quick = "保留一半的输入"
        menu.begin("搜索")
        menu.query = "截图"
        menu.moveSearch(2, count: 3)
        menu.query = "贴图"
        XCTAssertEqual(menu.searchIndex, 0)

        menu.close(restore: false)
        XCTAssertNil(menu.editing)
        XCTAssertTrue(menu.query.isEmpty)
        XCTAssertEqual(menu.quick, "保留一半的输入")
        menu.begin("待办")
        menu.escape()
        XCTAssertTrue(menu.quick.isEmpty)
    }

    @MainActor func testProxyTabLivesInTopSegmentedBarAndClearsNodeFilterOnEsc() throws {
        let suite = "shoubian.menu.proxy.tab." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("shoubian-menu-transfer-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let menu = MenuPanel(defaults: defaults)
        menu.selectTab(.proxy)
        XCTAssertEqual(menu.selectedTab, .proxy)
        XCTAssertEqual(defaults.string(forKey: "menu.selectedTab"), MenuTab.proxy.rawValue)

        menu.nodeQuery = "香港"
        menu.handleEscapeKey()
        XCTAssertTrue(menu.nodeQuery.isEmpty)
        XCTAssertEqual(menu.selectedTab, .proxy)

        // 验证状态栏第二栏为局域网快传，支持持久化与搜索内展开返回
        XCTAssertEqual(MenuTab.allCases, [.toolbox, .transfer, .proxy])
        menu.selectTab(.transfer)
        XCTAssertEqual(menu.selectedTab, .transfer)
        XCTAssertEqual(defaults.string(forKey: "menu.selectedTab"), MenuTab.transfer.rawValue)

        menu.selectTab(.toolbox)
        XCTAssertEqual(menu.selectedTab, .toolbox)
        menu.begin("搜索")
        menu.query = "快传"
        menu.begin("局域网快传")
        XCTAssertEqual(menu.editing, "局域网快传")
        XCTAssertEqual(menu.backLabel, "返回搜索")
        menu.escape()
        XCTAssertEqual(menu.editing, "搜索")
        XCTAssertEqual(menu.query, "快传")
        menu.escape()
        XCTAssertNil(menu.editing)

        // 验证状态栏局域网快传免开主界面即可更改保存目录与发送剪贴板文本到待发队列
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let store = TransferStore(fileURL: tempDir.appendingPathComponent("transfer.json"))
        var config = TransferConfiguration.makeDefault()
        config.autoStart = false
        config.preferredPort = 0
        config.saveDirectoryPath = tempDir.appendingPathComponent("Downloads").path
        store.save(config)
        let transfer = TransferController(store: store, enableDiscovery: false, loopbackOnly: true, pasteboard: pasteboard)
        defer { transfer.shutdown() }
        let customSave = tempDir.appendingPathComponent("CustomSave", isDirectory: true)
        try FileManager.default.createDirectory(at: customSave, withIntermediateDirectories: true)
        transfer.applySaveDirectory(customSave)
        XCTAssertEqual(transfer.saveDirectoryURL.standardizedFileURL, customSave.standardizedFileURL)

        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("状态栏一键快传剪贴板内容", forType: .string))
        XCTAssertEqual(transfer.sendPasteboardToPhone(), 1)
        XCTAssertEqual(transfer.outgoingTransfers.count, 1)
        XCTAssertTrue(transfer.outgoingTransfers.first?.fileName.hasSuffix(".txt") == true)
    }

    func testAllLucideCatalogIconsRasterizeNonEmptyVectorPixels() throws {
        XCTAssertGreaterThanOrEqual(LucideIconCatalog.definitions.count, 240)
        for name in LucideIconCatalog.definitions.keys.sorted() {
            let raw = try XCTUnwrap(LucideIconCatalog.templateImage(name, size: 18))
            XCTAssertEqual(raw.size, NSSize(width: 18, height: 18), name)
            let image = Lucide.nsImage(name, size: 18, weight: .regular)
            XCTAssertEqual(image.size, NSSize(width: 20.5, height: 20.5), name)
            var rect = CGRect(x: 0, y: 0, width: 18, height: 18)
            guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
                XCTFail("图标无法光栅化为 CGImage: \(name)")
                continue
            }
            var pixels = [UInt8](repeating: 0, count: 18 * 18 * 4)
            guard let ctx = CGContext(
                data: &pixels,
                width: 18,
                height: 18,
                bitsPerComponent: 8,
                bytesPerRow: 18 * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                XCTFail("无法创建像素画布")
                return
            }
            ctx.draw(cgImage, in: rect)
            let nonTransparentCount = stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 8 }.count
            XCTAssertGreaterThan(nonTransparentCount, 4, "图标像素为空白: \(name)")
        }
        for alias in ["square.grid.2x2", "iphone.radiowaves.left.and.right", "waveform.path.ecg", "gearshape", "xmark"] {
            XCTAssertTrue(Lucide.contains(alias), "别名未生效: \(alias)")
        }
    }
}
