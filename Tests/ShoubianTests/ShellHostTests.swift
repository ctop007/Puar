import XCTest
import AppKit
import Carbon
import SwiftUI
@testable import Shoubian

final class ShellHostTests: XCTestCase {
    @MainActor func testMenuPlacementScrollAppearanceAndEditing() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let app = AppDelegate(); defer { app.shortcuts.shutdown() }
        XCTAssertEqual(app.appearance,"跟随系统")
        for action in ToolAction.allCases {
            XCTAssertTrue(Lucide.contains(action.symbol), action.title)
            XCTAssertGreaterThan(Lucide.nsImage(action.symbol).size.width, 0, action.title)
        }
        let desk = OrganizerController(database:dir.appendingPathComponent("items.sqlite"))
        XCTAssertTrue(desk.save(DeskItem(kind:.todo,title:"检查第一份草稿")))
        XCTAssertTrue(desk.save(DeskItem(kind:.todo,title:"核对明天的安排")))
        let menu = MenuPanel(); defer { menu.close(restore:false) }
        let area = CGRect(x:-1110,y:40,width:900,height:740)
        let panel = menu.prepare(app:app,desk:desk,anchor:CGRect(x:area.maxX-13,y:area.maxY,width:12,height:8),area:area)
        XCTAssertEqual(panel.frame.maxX,area.maxX,accuracy:0.01)
        XCTAssertEqual(panel.frame.maxY,area.maxY,accuracy:0.01)
        XCTAssertEqual(panel.frame.width, MenuPanel.preferredWidth); XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.becomesKeyOnlyIfNeeded)
        let openHeight = panel.frame.height
        XCTAssertGreaterThan(openHeight,320)
        let container = try XCTUnwrap(panel.contentView)
        for (name,style) in [("menu-light",NSAppearance.Name.aqua),("menu-dark",.darkAqua)] {
            panel.appearance = NSAppearance(named:style)
            try await settle(container)
            try save(container,name)
        }
        menu.selectTab(.transfer)
        try await settle(container)
        XCTAssertGreaterThan(panel.frame.height, 260)
        try save(container, "menu-transfer")
        menu.selectTab(.toolbox)
        try await settle(container)
        menu.begin("搜索")
        menu.query = "翻译"
        try await settle(container)
        let search = try XCTUnwrap(descendants(container).compactMap { $0 as? NSTextField }.first { $0.placeholderString == "搜索命令" })
        let searchEditor = NSTextView()
        XCTAssertTrue(search.delegate?.control?(search, textView: searchEditor, doCommandBy: #selector(NSResponder.moveDown(_:))) == true)
        XCTAssertEqual(menu.searchIndex, 1)
        try save(container, "menu-search")
        menu.query = "贴图"
        try await settle(container)
        XCTAssertEqual(menu.searchIndex, 0)
        menu.escape()
        menu.editing = "待办"; menu.resizeToContent(); try await settle(container)
        let field = try XCTUnwrap(descendants(container).compactMap { $0 as? NSTextField }.first { $0.placeholderString?.contains("回车") == true })
        let delegate = try XCTUnwrap(field.delegate)
        let input = NSTextView(frame:CGRect(x:0,y:0,width:20,height:20))
        container.addSubview(input); panel.makeFirstResponder(input)
        input.setMarkedText("ni",selectedRange:NSRange(location:2,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        XCTAssertTrue(menu.hasMarkedText)
        XCTAssertEqual(delegate.control?(field,textView:input,doCommandBy:#selector(NSResponder.insertNewline(_:))),false)
        menu.escape(); XCTAssertEqual(menu.editing,"待办")
        XCTAssertEqual(desk.items.count,2)
        input.unmarkText()
        menu.quick = "你好"; try await settle(container)
        XCTAssertEqual(delegate.control?(field,textView:input,doCommandBy:#selector(NSResponder.insertNewline(_:))),true)
        XCTAssertEqual(desk.items.count,3); XCTAssertEqual(desk.recent.first?.title,"你好")
        menu.escape(); XCTAssertNil(menu.editing); XCTAssertTrue(menu.quick.isEmpty)
        menu.escape(); XCTAssertNil(panel.contentView)
        let small = CGRect(x:-320,y:20,width:290,height:180)
        menu.selectTab(.toolbox)
        let narrow = menu.prepare(app:app,desk:desk,anchor:CGRect(x:small.minX,y:small.maxY,width:10,height:10),area:small)
        XCTAssertEqual(narrow.frame,small)
        let scroll = try XCTUnwrap(narrow.contentView as? NSScrollView)
        let doc = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(doc.frame.height,small.height)
        doc.scroll(CGPoint(x:0,y:120)); XCTAssertNotEqual(scroll.contentView.bounds.minY,0)
        var opened = false
        menu.openMain = { opened = true }
        menu.showMain()
        XCTAssertTrue(opened)
        XCTAssertNil(narrow.contentView)
    }

    @MainActor func testSettingsAtMinimumSizeAndShortcutConflictRetainsBinding() async throws {
        _ = NSApplication.shared
        let app = AppDelegate(); defer { app.shortcuts.shutdown() }
        let id = "ShoubianShellTest." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName:id))
        defer { prefs.removePersistentDomain(forName:id) }
        let keys = Shortcuts(defaults:prefs); defer { keys.shutdown() }
        let modifiers = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        let old = KeyChord(code:UInt32(kVK_F19),modifiers:modifiers,label:"F19")
        XCTAssertTrue(keys.set(.notes,old))
        var run = 0, recorded:KeyChord?
        keys.invoke = { _ in run += 1 }
        keys.recordBinding = { recorded = $0 }
        keys.pressed(.capture); XCTAssertTrue(try XCTUnwrap(recorded).sameBinding(ToolAction.capture.initial!))
        XCTAssertEqual(run,0)
        XCTAssertFalse(keys.set(.notes,recorded))
        XCTAssertEqual(keys.chords[.notes],old)
        XCTAssertEqual(try JSONDecoder().decode(KeyChord.self,from: XCTUnwrap(prefs.data(forKey:"key.notes"))),old)
        if let reserved = Shortcuts.systemBindings().first(where:{ $0.code < 128 && $0.modifiers != 0 }) {
            XCTAssertFalse(keys.set(.notes,reserved)); XCTAssertEqual(keys.chords[.notes],old)
        }
        keys.recordBinding = nil; keys.pressed(.notes); XCTAssertEqual(run,1)
        let size = CGSize(width:610,height:390)
        let w = NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:true)
        w.isReleasedWhenClosed = false; defer { w.close() }
        let view = NSHostingView(rootView:SettingsView(app:app,keys:keys))
        w.contentView = view; w.setContentSize(size); w.appearance = NSAppearance(named:.aqua)
        app.settingsPage = "快捷键"
        try await settle(view); try save(view,"settings-shortcuts")
        XCTAssertEqual(view.bounds.size,size)
    }

    @MainActor func testOrganizerGroupsHistoryAndSelectsNoteOnOpen() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let desk = OrganizerController(database: root.appendingPathComponent("organizer.sqlite"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for (offset,title) in [(0,"当天第一项"),(7260,"当天第二项"),(86400,"前一天的任务")] {
            var task = DeskItem(kind:.todo,title:title); task.completed = now.addingTimeInterval(-Double(offset))
            XCTAssertTrue(desk.save(task))
        }
        var note = DeskItem(kind:.note,title:"海岸观察")
        note.body = "明天上午，带上记录本去潮池。"
        XCTAssertTrue(desk.save(note))
        desk.section = "完成历史"
        let view = DeskView(model:desk)
        XCTAssertEqual(DeskDay.timeline(desk.items.filter { $0.completed != nil }, history: true).count, 2)
        let w = NSWindow(contentRect:CGRect(x:0,y:0,width:710,height:430),styleMask:[.titled,.closable],backing:.buffered,defer:true)
        w.isReleasedWhenClosed = false; defer { w.close() }
        let paper = NSHostingView(rootView:view.background(Color(nsColor:.windowBackgroundColor)))
        w.contentView = paper
        try await settle(paper); try save(paper,"organizer-history")
        desk.section = "笔记"; try await settle(paper)
        XCTAssertEqual(desk.selection,note.id); try save(paper,"organizer-note")
        desk.editingNote = note.id; try await settle(paper)
        XCTAssertNil(w.attachedSheet)
        let editor = try XCTUnwrap(descendants(paper).compactMap { $0 as? NSTextView }.first { $0.string == note.body })
        XCTAssertTrue(editor.isEditable)
        try save(paper,"organizer-note-editor")
    }

    @MainActor func testLocalSubscriptionPreviewShowsBothNodesBeforeImport() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let domain = "ShoubianSubscriptionPreview." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = ProxyController(defaults: defaults, sessionsRoot: directory)
        defer { model.shutdown() }
        let configuration = """
        proxies:
          - {name: North Harbor, type: http, server: 127.0.0.1, port: 18001}
          - {name: South Garden, type: socks5, server: 127.0.0.1, port: 18002}
        """
        let file = directory.appendingPathComponent("本地节点样例.yaml")
        try Data(configuration.utf8).write(to: file)
        model.page = "订阅"
        model.fetch(file: file)
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while model.syncing && clock.now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        let preview = try XCTUnwrap(model.preview, model.status)
        XCTAssertEqual(preview.nodes.map(\.name), ["North Harbor", "South Garden"])
        XCTAssertTrue(model.library.sources.isEmpty)
        XCTAssertFalse(model.active)

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 775, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: .aqua)
        let view = NSHostingView(rootView: RelayView(model: model).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = view
        try await settle(view)
        try save(view, "proxy-subscription-preview")
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let words = try await CaptureOCR.recognize(XCTUnwrap(bitmap.cgImage))
        let text = words.map(\.text).joined(separator: " ").lowercased()
        XCTAssertTrue(text.contains("north harbor"), text)
        XCTAssertTrue(text.contains("south garden"), text)
    }

    @MainActor func testLiveMenuPassivelyOpensAndReceivesShortEscapeWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["SHOUBIAN_SHELL_LIVE"] == "1" else { throw XCTSkip("设置 SHOUBIAN_SHELL_LIVE=1 验证本机可见菜单") }
        _ = NSApplication.shared
        let app = AppDelegate()
        app.disabled.insert("待办与笔记")
        let menu = MenuPanel(); menu.app = app
        defer { menu.close(restore:false); app.shortcuts.shutdown() }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        menu.toggle(nil)
        try await Task.sleep(for:.milliseconds(80))
        let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? ToolboxPanel }.first(where: { $0.isVisible }))
        XCTAssertFalse(panel.isKeyWindow); XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,front)
        var event: EventRef?
        XCTAssertEqual(CreateEvent(nil,OSType(kEventClassKeyboard),UInt32(kEventHotKeyPressed),0,0,&event),noErr)
        let press = try XCTUnwrap(event)
        defer { ReleaseEvent(press) }
        var hotKey = EventHotKeyID(signature:0x53424553,id:1)
        XCTAssertEqual(SetEventParameter(press,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
            MemoryLayout<EventHotKeyID>.size,&hotKey),noErr)
        XCTAssertEqual(SendEventToEventTarget(press,GetApplicationEventTarget()),noErr)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,front)
        print("原生菜单未取得键盘焦点，前台应用保持不变；单次 Carbon Esc 事件已关闭菜单")
    }
    @MainActor private func settle(_ view:NSView) async throws {
        for _ in 0..<5 { view.layoutSubtreeIfNeeded(); view.displayIfNeeded(); try await Task.sleep(for:.milliseconds(18)) }
    }
    @MainActor private func descendants(_ v:NSView) -> [NSView] { v.subviews.flatMap { [$0] + descendants($0) } }
    @MainActor private func save(_ v:NSView,_ name:String) throws {
        guard let p = ProcessInfo.processInfo.environment["SHOUBIAN_SHELL_EVIDENCE"] else { return }
        let out = URL(fileURLWithPath:p,isDirectory:true)
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let rep = try XCTUnwrap(v.bitmapImageRepForCachingDisplay(in:v.bounds))
        v.cacheDisplay(in:v.bounds,to:rep)
        try XCTUnwrap(rep.representation(using:.png,properties:[:])).write(to:out.appendingPathComponent(name+".png"))
    }
}
