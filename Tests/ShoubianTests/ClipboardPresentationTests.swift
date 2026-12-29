import AppKit
import SwiftUI
import XCTest
@testable import Shoubian

final class ClipboardPresentationTests: XCTestCase {
    func testEdgesRespectVisibleBoundsOnOffsetAndNarrowDisplays() {
        for visible in [CGRect(x: -1536, y: 75, width: 1510, height: 840),
                        CGRect(x: 360, y: 900, width: 256, height: 225)] {
            for edge in ClipPanelEdge.allCases {
                let panel = edge.frame(in: visible)
                XCTAssertTrue(visible.contains(panel))
                if edge.isHorizontal { XCTAssertEqual(panel.width, visible.width) }
                else { XCTAssertEqual(panel.height, visible.height) }
                switch edge {
                case .bottom: XCTAssertEqual(panel.minY, visible.minY)
                case .top: XCTAssertEqual(panel.maxY, visible.maxY)
                case .left: XCTAssertEqual(panel.minX, visible.minX)
                case .right: XCTAssertEqual(panel.maxX, visible.maxX)
                }
            }
        }
    }

    @MainActor func testLivePanelSwitchKeepsQueryAndSelectionAcrossAllEdges() async throws {
        _ = NSApplication.shared
        let domain = UUID().uuidString
        let db = FileManager.default.temporaryDirectory.appendingPathComponent(domain).appendingPathComponent("clips.sqlite")
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        let owner = ClipboardController(defaults: prefs, pasteboard: board, database: db)
        defer {
            owner.shutdown()
            board.releaseGlobally()
            prefs.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: db.deletingLastPathComponent())
        }
        let store = ClipRepository(url: db)
        let clips = [("设计评审\n周四下午三点，一起看新版设置。", "邮件"), ("https://developer.apple.com/design/", "Safari"),
                     ("市集清单\n咖啡豆、花束、燕麦曲奇。", "备忘录"), ("窗边的灯光\n试试薄荷绿搭配暖灰。", "邮件")]
        for (i, clip) in clips.enumerated() {
            try store.record(clip.0, source: clip.1, now: Date().addingTimeInterval(Double(-i)), days: 7, limit: 20)
        }
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/AppIcon.png")
        let picture = try XCTUnwrap(ClipImage(data: Data(contentsOf: resources)))
        try store.record(picture, source: "预览", now: Date().addingTimeInterval(-5), days: 7, limit: 20)
        let screen = try XCTUnwrap(ClipScreen.connected.first)
        let anchor = ClipAnchor(rect: CGRect(x: screen.visible.midX, y: screen.visible.midY, width: 1, height: 16),
                                screen: screen, atCaret: true)
        let trigger = ClipInvocation(app: nil, element: nil, range: nil, anchor: anchor, canTargetPaste: false)
        XCTAssertEqual(owner.presentation, .caret)
        XCTAssertEqual(owner.edge, .bottom)
        owner.show(invocation: trigger)
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "快捷剪贴板" && $0.isVisible })
        let surface = try XCTUnwrap(window.contentView)
        let table = try XCTUnwrap(descendant(NSTableView.self, surface))
        let popup = try XCTUnwrap(table.delegate as? ClipPopup)
        let search = try XCTUnwrap(descendant(NSSearchField.self, surface))
        let deadline = ContinuousClock.now + .seconds(3)
        while table.numberOfRows != clips.count + 1 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(table.numberOfRows, clips.count + 1)
        window.appearance = NSAppearance(named: .aqua)
        try await snapshot(surface, name: "caret")
        window.appearance = NSAppearance(named: .darkAqua)
        try await snapshot(surface, name: "caret-dark")
        window.appearance = NSAppearance(named: .aqua)
        owner.setPresentation(.shelf)
        let host = try XCTUnwrap(descendant(ClipShelfHost.self, surface))
        let model = host.rootView.model
        XCTAssertTrue(window.firstResponder === host)
        XCTAssertTrue(table.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(host.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(model.items.last?.isImage == true)
        try await snapshot(surface, name: "bottom")
        window.appearance = NSAppearance(named: .darkAqua)
        try await snapshot(surface, name: "bottom-dark")
        window.appearance = NSAppearance(named: .aqua)
        func press(_ code: UInt16, _ chars: String, modifiers: NSEvent.ModifierFlags = []) throws {
            let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: chars,
                charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code))
            XCTAssertTrue(popup.handle(key))
        }
        let pictureItem = try XCTUnwrap(model.items.last)
        model.select(pictureItem)
        let shelfFrame = window.frame
        try press(49, " ")
        let picturePanel = try XCTUnwrap(window.childWindows?.first as? ClipPreviewPanel)
        XCTAssertTrue(picturePanel.isVisible)
        let imageView = try XCTUnwrap(picturePanel.contentView as? NSImageView)
        let imageDeadline = ContinuousClock.now + .seconds(2)
        while (imageView.image?.size.width ?? 0) < 512 && ContinuousClock.now < imageDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThanOrEqual(imageView.image?.size.width ?? 0, 512)
        XCTAssertEqual(window.frame, shelfFrame)
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(host.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(picturePanel.frame.intersects(window.frame))
        try await snapshot(try XCTUnwrap(imageView.superview), name: "image-preview")
        picturePanel.performClose(nil)
        XCTAssertFalse(picturePanel.isVisible)
        XCTAssertEqual(model.selected, pictureItem.id)
        XCTAssertTrue(window.firstResponder === host)
        search.stringValue = "邮件"
        popup.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
        XCTAssertEqual(model.items.count, 2)
        try press(124, "\u{f703}")
        XCTAssertEqual(model.selected, model.items[1].id)
        let chosen = model.items[1]
        for edge in ClipPanelEdge.allCases {
            owner.setPresentation(.shelf, edge: edge)
            XCTAssertEqual(window.frame, edge.frame(in: screen.visible))
            XCTAssertEqual(model.selected, chosen.id)
            XCTAssertEqual(search.stringValue, "邮件")
        }
        try await snapshot(surface, name: "right")
        try press(49, " ")
        let textPanel = try XCTUnwrap(window.childWindows?.first as? ClipPreviewPanel)
        XCTAssertTrue(textPanel.isVisible)
        XCTAssertEqual((textPanel.firstResponder as? NSTextView)?.string, chosen.text)
        XCTAssertFalse(host.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(window.frame, ClipPanelEdge.right.frame(in: screen.visible))
        try await snapshot(try XCTUnwrap(textPanel.contentView?.superview), name: "text-preview")
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: textPanel.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        NSApp.postEvent(escape, atStart: true)
        let closeDeadline = ContinuousClock.now + .seconds(2)
        while textPanel.isVisible && ContinuousClock.now < closeDeadline {
            if let next = NSApp.nextEvent(matching: .keyDown, until: Date(), inMode: .default, dequeue: true) {
                NSApp.sendEvent(next)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(textPanel.isVisible)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(window.firstResponder === host)
        XCTAssertEqual(model.selected, chosen.id)
        owner.setPresentation(.caret)
        XCTAssertEqual(table.selectedRow, 1)
        XCTAssertTrue(window.firstResponder === table)
        owner.setPresentation(.shelf)
        XCTAssertEqual(owner.edge, .right)
        try press(36, "\r")
        XCTAssertEqual(board.string(forType: .string), chosen.text)
        XCTAssertFalse(window.isVisible)
        owner.show(invocation: trigger)
        XCTAssertEqual(window.frame, ClipPanelEdge.right.frame(in: screen.visible))
        XCTAssertEqual(search.stringValue, "")
        // 默认启用“使用后移至最前”，上一步取用的 chosen 已置顶，原第 1 条顺移到第 2 位（⌘2）。
        try press(19, "2", modifiers: .command)
        XCTAssertEqual(board.string(forType: .string), clips[0].0)
        let reopened = ClipboardController(defaults: prefs, pasteboard: board, database: db)
        defer { reopened.shutdown() }
        XCTAssertEqual(reopened.presentation, .shelf)
        XCTAssertEqual(reopened.edge, .right)
        let settings = NSHostingView(rootView: ClipSettings(controller: reopened, hostWindow: { nil }))
        let settingsWindow = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 530, height: 650), styleMask: [.titled], backing: .buffered, defer: false)
        settingsWindow.contentView = settings
        try await snapshot(settings, name: "settings")
    }

    @MainActor func testShelfSlideStartOffsetMatchesAllEdges() {
        let size = CGSize(width: 320, height: 270)
        XCTAssertEqual(ClipPopup.shelfSlideStartOffset(edge: .bottom, size: size, flipped: false), CGPoint(x: 0, y: -270))
        XCTAssertEqual(ClipPopup.shelfSlideStartOffset(edge: .top, size: size, flipped: false), CGPoint(x: 0, y: 270))
        XCTAssertEqual(ClipPopup.shelfSlideStartOffset(edge: .left, size: size, flipped: false), CGPoint(x: -320, y: 0))
        XCTAssertEqual(ClipPopup.shelfSlideStartOffset(edge: .right, size: size, flipped: false), CGPoint(x: 320, y: 0))
        XCTAssertEqual(ClipPopup.shelfSlideStartOffset(edge: .bottom, size: size, flipped: true), CGPoint(x: 0, y: 270))
        XCTAssertEqual(ClipPopup.shelfSlideStartOffset(edge: .top, size: size, flipped: true), CGPoint(x: 0, y: -270))
    }

    @MainActor func testReusedShelfPopupUsesSingleTransformSlideWithoutTransitionGhosting() async throws {
        _ = NSApplication.shared
        let domain = UUID().uuidString
        let db = FileManager.default.temporaryDirectory.appendingPathComponent(domain).appendingPathComponent("clips.sqlite")
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        let board = NSPasteboard.withUniqueName()
        prefs.set(ClipPresentation.shelf.rawValue, forKey: ClipPref.presentation)
        prefs.set(ClipPanelEdge.bottom.rawValue, forKey: ClipPref.edge)
        let owner = ClipboardController(defaults: prefs, pasteboard: board, database: db)
        defer {
            owner.shutdown()
            board.releaseGlobally()
            prefs.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: db.deletingLastPathComponent())
        }
        let store = ClipRepository(url: db)
        try store.record("测试条目 A", source: "测试", now: Date(), days: 7, limit: 20)
        let screen = try XCTUnwrap(ClipScreen.connected.first)
        let anchor = ClipAnchor(rect: CGRect(x: screen.visible.midX, y: screen.visible.midY, width: 1, height: 16),
                                screen: screen, atCaret: false)
        let trigger = ClipInvocation(app: nil, element: nil, range: nil, anchor: anchor, canTargetPaste: false)

        // 首次弹出后关闭并在 5 秒缓存窗口内再次弹出，复用同一窗口实例。
        owner.show(invocation: trigger)
        let firstWindow = try XCTUnwrap(NSApp.windows.first { $0.title == "快捷剪贴板" && $0.isVisible })
        let viewport = try XCTUnwrap(firstWindow.contentView)
        let surface = try XCTUnwrap(descendant(ClipPanelSurface.self, viewport))
        XCTAssertTrue(viewport.layer?.masksToBounds == true)
        XCTAssertNil(viewport.layer?.animation(forKey: "showShelf"))

        owner.dismiss(returnFocus: false)
        XCTAssertFalse(firstWindow.isVisible)
        XCTAssertNil(surface.layer?.animation(forKey: "showShelf"))

        owner.show(invocation: trigger)
        let secondWindow = try XCTUnwrap(NSApp.windows.first { $0.title == "快捷剪贴板" && $0.isVisible })
        XCTAssertTrue(secondWindow === firstWindow, "5 秒内再次弹出应复用缓存窗口")
        XCTAssertNil(viewport.layer?.animation(forKey: "showShelf"), "不应在根容器上挂载 CATransition")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let rawAnimation = try XCTUnwrap(surface.layer?.animation(forKey: "showShelf"))
            XCTAssertFalse(rawAnimation is CATransition)
            let animation = try XCTUnwrap(rawAnimation as? CABasicAnimation)
            XCTAssertEqual(animation.keyPath, "transform")
            XCTAssertEqual(animation.fillMode, .backwards)
        }
    }

    @MainActor private func descendant<T: NSView>(_ type: T.Type, _ view: NSView) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = descendant(type, child) { return match }
        }
        return nil
    }

    @MainActor private func snapshot(_ view: NSView, name: String) async throws {
        guard let path = ProcessInfo.processInfo.environment["SHOUBIAN_PANEL_SNAPSHOTS"] else { return }
        try await Task.sleep(for: .milliseconds(150))
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
    }
}
