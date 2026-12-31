import AppKit
import XCTest
@testable import Shoubian

final class ClipboardPinTests: XCTestCase {
    private func makePNGData(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        return try CapturePNG.encode(image)
    }

    @MainActor
    func testPinCollectionPinsNormalAndOversizedImagesWithCascade() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let pins = PinCollection()
        defer { pins.shutdown() }

        let normalData = try makePNGData(width: 240, height: 160)
        let normalImage = try XCTUnwrap(PinCollection.decodeImage(normalData))
        let firstPin = try XCTUnwrap(pins.pin(image: normalImage, on: screen))
        let secondPin = try XCTUnwrap(pins.pin(image: normalImage, on: screen))
        XCTAssertEqual(pins.pins.count, 2)
        XCTAssertTrue(firstPin.window.isVisible)
        XCTAssertTrue(secondPin.window.isVisible)
        let scale = max(1, screen.backingScaleFactor)
        XCTAssertEqual(firstPin.imageFrame.width, CGFloat(normalImage.width) / scale, accuracy: 1)
        XCTAssertEqual(firstPin.imageFrame.height, CGFloat(normalImage.height) / scale, accuracy: 1)
        XCTAssertEqual(secondPin.imageFrame.minX - firstPin.imageFrame.minX, 16, accuracy: 1)
        XCTAssertEqual(firstPin.imageFrame.minY - secondPin.imageFrame.minY, 16, accuracy: 1)

        // 超大尺寸图片在屏幕内自动缩放到 82% 安全区内，同时保持 1:1 原始基准尺寸。
        let hugeWidth = Int(screen.visibleFrame.width * scale * 2)
        let hugeHeight = Int(screen.visibleFrame.height * scale * 2)
        let hugeData = try makePNGData(width: hugeWidth, height: hugeHeight)
        let hugeImage = try XCTUnwrap(PinCollection.decodeImage(hugeData))
        let hugePin = try XCTUnwrap(pins.pin(image: hugeImage, on: screen))
        XCTAssertLessThanOrEqual(hugePin.imageFrame.width, screen.visibleFrame.width * 0.82 + 2)
        XCTAssertLessThanOrEqual(hugePin.imageFrame.height, screen.visibleFrame.height * 0.82 + 2)
        XCTAssertEqual(hugePin.baseSize.width, CGFloat(hugeWidth) / scale, accuracy: 1)
        XCTAssertEqual(hugePin.baseSize.height, CGFloat(hugeHeight) / scale, accuracy: 1)
    }

    @MainActor
    func testClipboardPopupMenuAndCommandPPinImageItemsOnly() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = folder.appendingPathComponent("clips.sqlite")
        let domain = "shoubian.clippin.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        let pins = PinCollection(pasteboard: board, defaults: defaults, library: folder.appendingPathComponent("pins"))
        let owner = ClipboardController(defaults: defaults, pasteboard: board, database: db)
        defer {
            owner.shutdown()
            pins.shutdown()
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }

        let store = ClipRepository(url: db)
        let now = Date()
        let picture = try XCTUnwrap(ClipImage(data: try makePNGData(width: 280, height: 180)))
        try store.record("普通文本记录", source: "备忘录", now: now.addingTimeInterval(-10), days: 7, limit: 20)
        try store.record(picture, source: "Puar", now: now, days: 7, limit: 20)

        let screen = try XCTUnwrap(ClipScreen.connected.first)
        let anchor = ClipAnchor(rect: CGRect(x: screen.visible.midX, y: screen.visible.midY, width: 1, height: 16),
                                screen: screen, atCaret: true)
        let trigger = ClipInvocation(app: nil, element: nil, range: nil, anchor: anchor, canTargetPaste: false)

        // 未注入 onPinImage 时，图片右键菜单不应出现“贴图到桌面”。
        owner.show(invocation: trigger)
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "快捷剪贴板" && $0.isVisible })
        let content = try XCTUnwrap(window.contentView)
        func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            if let match = view as? T { return match }
            return view.subviews.lazy.compactMap { descendant(type, in: $0) }.first
        }
        let table = try XCTUnwrap(descendant(NSTableView.self, in: content))
        let popup = try XCTUnwrap(table.delegate as? ClipPopup)
        let loadDeadline = ContinuousClock.now + .seconds(3)
        while table.numberOfRows != 2 && ContinuousClock.now < loadDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(table.numberOfRows, 2)

        func rowMenu(at row: Int) throws -> NSMenu {
            let point = table.convert(NSPoint(x: 12, y: table.rect(ofRow: row).midY), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: .rightMouseDown, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1
            ))
            return try XCTUnwrap(table.menu(for: event))
        }

        XCTAssertNil(try rowMenu(at: 0).item(withTitle: "贴图到桌面"))

        // 注入 onPinImage 后：图片行显示“贴图到桌面（⌘P）”，文本行不显示。
        owner.onPinImage = { [weak pins] image, targetScreen in
            pins?.pin(image: image, on: targetScreen)
        }
        popup.reload()

        let imageMenu = try rowMenu(at: 0)
        let pinMenuItem = try XCTUnwrap(imageMenu.item(withTitle: "贴图到桌面"))
        XCTAssertEqual(pinMenuItem.keyEquivalent, "p")
        XCTAssertNil(try rowMenu(at: 1).item(withTitle: "贴图到桌面"))

        // 通过菜单触发贴图：关闭剪贴板浮窗并在屏幕上生成贴图。
        imageMenu.performActionForItem(at: imageMenu.index(of: pinMenuItem))
        let firstPinDeadline = ContinuousClock.now + .seconds(3)
        while pins.pins.count != 1 && ContinuousClock.now < firstPinDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(pins.pins.count, 1)
        XCTAssertEqual(pins.pins[0].bitmap.width, 280)
        XCTAssertEqual(pins.pins[0].bitmap.height, 180)
        XCTAssertFalse(window.isVisible)

        // 切换到卡片面板模式，通过 ⌘P 快捷键贴图；同时验证文本项按 ⌘P 不触发贴图。
        owner.setPresentation(.shelf)
        owner.show(invocation: trigger)
        XCTAssertTrue(window.isVisible)
        let host = try XCTUnwrap(descendant(ClipShelfHost.self, in: content))
        XCTAssertTrue(window.firstResponder === host)
        let cmdP = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "p", charactersIgnoringModifiers: "p", isARepeat: false, keyCode: 35
        ))
        XCTAssertTrue(popup.handle(cmdP))
        let secondPinDeadline = ContinuousClock.now + .seconds(3)
        while pins.pins.count != 2 && ContinuousClock.now < secondPinDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(pins.pins.count, 2)
        XCTAssertFalse(window.isVisible)

        // 预览面板打开期间按 ⌘P 同样可以直接贴图并关闭浮窗与预览面板。
        owner.show(invocation: trigger)
        let space = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
        ))
        XCTAssertTrue(popup.handle(space))
        let preview = try XCTUnwrap(window.childWindows?.first as? ClipPreviewPanel)
        XCTAssertTrue(preview.isVisible)
        let previewCmdP = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: preview.windowNumber, context: nil,
            characters: "p", charactersIgnoringModifiers: "p", isARepeat: false, keyCode: 35
        ))
        XCTAssertTrue(popup.handle(previewCmdP))
        let thirdPinDeadline = ContinuousClock.now + .seconds(3)
        while pins.pins.count != 3 && ContinuousClock.now < thirdPinDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(pins.pins.count, 3)
        XCTAssertFalse(preview.isVisible)
        XCTAssertFalse(window.isVisible)

        // 工作台路径（直接调用 pinImage）对文本条目返回 false，对图片条目返回 true 并创建贴图。
        let textItem = try XCTUnwrap(owner.history.first { !$0.isImage })
        let imageItem = try XCTUnwrap(owner.history.first { $0.isImage })
        let textPinned = await owner.pinImage(textItem)
        XCTAssertFalse(textPinned)
        XCTAssertEqual(pins.pins.count, 3)
        let directPinned = await owner.pinImage(imageItem)
        XCTAssertTrue(directPinned)
        XCTAssertEqual(pins.pins.count, 4)
    }
}
