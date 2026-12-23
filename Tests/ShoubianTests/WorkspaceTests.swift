import AppKit
import XCTest
@testable import Shoubian

final class WorkspaceTests: XCTestCase {
    @MainActor
    func testWorkbenchAndSettingsRoutesUseOneWindowAndTheSameNotes() async throws {
        _ = NSApplication.shared
        // 截图使用应用自己的图标，避免将 XCTest 宿主图标误作侧栏标识。
        let hostIcon = NSApp.applicationIconImage
        let icon = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/AppIcon.icns")
        NSApp.applicationIconImage = try XCTUnwrap(NSImage(contentsOf: icon))
        defer { NSApp.applicationIconImage = hostIcon }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let desk = OrganizerController(database: directory.appendingPathComponent("organizer.sqlite"))
        XCTAssertTrue(desk.save(DeskItem(kind: .todo, title: "整理这周的设计参考")))
        XCTAssertTrue(desk.save(DeskItem(kind: .todo, title: "给访谈录音添加笔记")))
        let note = DeskItem(kind: .note, title: "周一的工作清单", body: "把需要的工具留在手边。")
        XCTAssertTrue(desk.save(note))
        let app = AppDelegate(organizer: desk)
        defer { app.workspaceWindow?.close(); app.settingsWindow?.close(); app.shortcuts.shutdown() }
        app.showWorkspace()
        let window = try XCTUnwrap(app.workspaceWindow)
        XCTAssertEqual(window.title, "Puar")
        let content = try XCTUnwrap(window.contentView)
        window.setContentSize(NSSize(width: 960, height: 630))
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(app.workspacePage, .home)
        XCTAssertEqual(Set(WorkspacePage.allCases.compactMap { $0.action?.module }), Set(app.modules))
        for (name, appearance) in [("workspace-light", NSAppearance.Name.aqua), ("workspace-dark", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            try await snapshot(content, name)
        }
        window.appearance = NSAppearance(named: .aqua)
        app.openOrganizer("笔记", selection: note.id)
        try await snapshot(content, "workspace-notes")
        XCTAssertTrue(window === app.workspaceWindow)
        XCTAssertEqual(desk.section, "笔记")
        XCTAssertEqual(desk.selection, note.id)
        XCTAssertEqual(window.title, WorkspacePage.organizer.rawValue)
        let hiddenModule = try XCTUnwrap(WorkspacePage.clipboard.action?.module)
        app.disabled.insert(hiddenModule)
        app.showWorkspace(.clipboard)
        XCTAssertFalse(app.enabled(.clipboard))
        XCTAssertTrue(window === app.workspaceWindow)
        app.showSettings(page: "模块")
        let settings = try XCTUnwrap(app.settingsWindow)
        XCTAssertEqual(app.settingsPage, "模块")
        XCTAssertFalse(settings === window)
        app.showSettings(page: "通用")
        XCTAssertTrue(app.settingsWindow === settings)
        settings.setContentSize(NSSize(width: 840, height: 620))
        try await snapshot(try XCTUnwrap(settings.contentView), "settings-general")
        settings.close()
        window.performClose(nil)
        XCTAssertNil(app.workspaceWindow)
        XCTAssertTrue(app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        XCTAssertEqual(app.workspacePage, .home)
        XCTAssertTrue(app.workspaceWindow?.isVisible == true)
    }

    @MainActor
    func testHideDockOnMinimizeOrdersOutWorkspaceAndKeepsState() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let hadPrevious = defaults.object(forKey: "dock.hideWhenBackground") != nil
        let previousValue = defaults.bool(forKey: "dock.hideWhenBackground")
        let priorPolicy = NSApp.activationPolicy()
        defer {
            if hadPrevious { defaults.set(previousValue, forKey: "dock.hideWhenBackground") }
            else { defaults.removeObject(forKey: "dock.hideWhenBackground") }
            _ = NSApp.setActivationPolicy(priorPolicy)
        }

        let app = AppDelegate()
        defer {
            app.hideDockOnMinimize = false
            app.workspaceWindow?.close()
            app.settingsWindow?.close()
            app.shortcuts.shutdown()
        }
        app.hideDockOnMinimize = false
        app.showWorkspace(.clipboard)
        let window = try XCTUnwrap(app.workspaceWindow)
        XCTAssertTrue(app.shouldShowDockIcon())

        app.hideDockOnMinimize = true
        XCTAssertTrue(app.shouldShowDockIcon())

        window.miniaturize(nil)
        XCTAssertTrue(app.workspaceWindow === window)
        XCTAssertEqual(app.workspacePage, .clipboard)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isMiniaturized)
        XCTAssertFalse(app.shouldShowDockIcon())

        app.showWorkspace()
        XCTAssertTrue(app.workspaceWindow === window)
        XCTAssertEqual(app.workspacePage, .clipboard)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(app.shouldShowDockIcon())

        app.hideDockOnMinimize = false
        XCTAssertTrue(app.shouldShowDockIcon())
    }

    @MainActor private func snapshot(_ view: NSView, _ name: String) async throws {
        for _ in 0..<4 {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }
        guard let location = ProcessInfo.processInfo.environment["SHOUBIAN_SHELL_EVIDENCE"] else { return }
        let destination = URL(fileURLWithPath: location, isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: destination.appendingPathComponent(name + ".png"))
    }
}
