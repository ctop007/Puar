import AppKit
import Carbon
import XCTest
@testable import Shoubian

@MainActor
final class WorkspaceNavigationTests: XCTestCase {
    func testQuickTodoSurvivesToolAndWindowChangesAndClearsOnlyAfterCommit() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let desk = OrganizerController(database: root.appendingPathComponent("notes.sqlite"))
        let app = AppDelegate(organizer: desk)
        defer { app.workspaceWindow?.close(); app.clip.shutdown(); app.shortcuts.shutdown() }
        app.showWorkspace(.organizer)
        desk.quickTodo = "  确认印刷日期  "
        XCTAssertTrue(app.navigate(to: .home))
        app.workspaceWindow?.performClose(nil)
        XCTAssertNil(app.workspaceWindow)
        app.showWorkspace(.organizer)
        XCTAssertEqual(desk.quickTodo, "  确认印刷日期  ")
        XCTAssertTrue(desk.hasQuickTodo)
        let item = try XCTUnwrap(desk.addQuickTodo { DeskItem(kind: .todo, title: $0, tags: ["印刷"]) })
        XCTAssertEqual(item.title, "确认印刷日期")
        XCTAssertEqual(desk.pendingTodos.first?.tags, ["印刷"])
        XCTAssertTrue(desk.quickTodo.isEmpty)
        XCTAssertNil(desk.addQuickTodo())
        XCTAssertEqual(desk.pendingTodos.count, 1)

        let unavailable = OrganizerController(database: root)
        unavailable.quickTodo = "还不能保存"
        XCTAssertNil(unavailable.addQuickTodo())
        XCTAssertEqual(unavailable.quickTodo, "还不能保存")
        XCTAssertFalse(unavailable.message.isEmpty)
    }

    func testSearchRecognizesPinyinSynonymsAndKeySymbolsWithoutOpeningServices() {
        let app = AppDelegate()
        defer { app.shortcuts.shutdown() }
        for (query, command) in [
            ("fanyi", WorkspaceCommand.page(.translation)), ("ＦＹ", .page(.translation)),
            ("jietuquzi", .tool(.regionOCR)), ("识别 文字", .tool(.regionOCR)),
            ("片段库", .destination(.snippets)), ("完成历史", .destination(.completed)),
            ("代理", .page(.proxy)), ("快传", .page(.transfer)),
            ("代理订阅", .destination(.sources)), ("代理规则", .destination(.rules)),
            ("代理节点", .destination(.nodes)), ("开机自启动", .settingsPage("通用")),
            ("检查更新", .settingsPage("关于")), ("深色", .settingsPage("通用")),
            ("finder", .settingsPage("右键助手")), ("⌘1", .page(.home))
        ] {
            XCTAssertEqual(WorkspaceCommand.results(for: query, in: app).first, command, query)
        }
        XCTAssertNil(app.existingRelay)
        XCTAssertNil(app.existingTransfer)
        let search = CommandSearch("Control+Option+A")
        XCTAssertNotNil(WorkspaceCommand.tool(.capture).rank(in: search, shortcut: "⌃⌥A"))
        XCTAssertNil(WorkspaceCommand.tool(.capture).rank(in: search, shortcut: "⌃⌥S"))
        XCTAssertNil(WorkspaceCommand.tool(.capture).rank(in: search, shortcut: "⌃⌥⇧A"))
        XCTAssertNil(WorkspaceCommand.page(.home).rank(in: CommandSearch("cmd+1"), shortcut: "⌘F1"))
        XCTAssertEqual(WorkspaceCommand.tool(.capture).rank(in: CommandSearch("alt ctrl a"), shortcut: "⌃⌥A"), 0)
        XCTAssertEqual(WorkspaceCommand.tool(.window(.left)).rank(in: CommandSearch("ctrl + alt + left"), shortcut: "⌃⌥←"), 0)
        XCTAssertTrue(MenuCommand.tool(.recording).matches(["luping"]))
        XCTAssertTrue(MenuCommand.tool(.clipboard).matches(["jtb"]))
        XCTAssertEqual(PreferencePage.matching("系统 日志").first, .data)
        XCTAssertEqual(PreferencePage.matching("快捷键").first, .shortcuts)
        XCTAssertEqual(PreferencePage.matching("麦克风").first, .permissions)
    }

    func testDeepLinksRespectDisabledModulesAndLoadOnlyRequestedContents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let desk = OrganizerController(database: root.appendingPathComponent("organizer.sqlite"))
        let app = AppDelegate(organizer: desk)
        defer { app.clip.shutdown(); app.shortcuts.shutdown() }
        app.disabled = [ToolAction.proxy.module, ToolAction.clipboard.module]
        XCTAssertFalse(WorkspaceCommand.results(for: "订阅", in: app).contains(.destination(.sources)))
        WorkspaceDestination.sources.open(in: app)
        WorkspaceDestination.snippets.open(in: app)
        XCTAssertEqual(app.workspacePage, .home)
        XCTAssertNil(app.existingRelay)
        app.disabled = []
        WorkspaceDestination.snippets.open(in: app)
        XCTAssertEqual(app.workspacePage, .clipboard)
        XCTAssertTrue(app.clip.showingSnippetLibrary)
        WorkspaceDestination.clipboardHistory.open(in: app)
        XCTAssertFalse(app.clip.showingSnippetLibrary)
        for section in [WorkspaceDestination.notes, .completed, .todos] {
            section.open(in: app)
            XCTAssertEqual(app.workspacePage, .organizer)
            XCTAssertEqual(desk.section, section.rawValue)
        }
        XCTAssertNil(app.existingRelay)
        XCTAssertNil(app.existingTransfer)
    }

    func testQuickSetupRoutesWindowLayoutsWithoutAmbiguousTitles() {
        for target in WorkspaceDestination.allCases {
            let command = WorkspaceCommand.destination(target)
            XCTAssertTrue(Lucide.contains(command.symbol), target.rawValue)
            XCTAssertEqual(MenuCommand.open(command).symbol, target.symbol)
        }
        for page in WorkspacePage.allCases {
            XCTAssertTrue(Lucide.contains(page.symbol), page.rawValue)
        }
        for pref in PreferencePage.allCases {
            XCTAssertTrue(Lucide.contains(pref.symbol), pref.rawValue)
        }
        for tab in MenuTab.allCases {
            XCTAssertTrue(Lucide.contains(tab.symbol), tab.title)
        }
        let hotkeys = WorkspacePage.allCases.map(\.shortcutKey).filter { !$0.isEmpty }
        XCTAssertFalse(hotkeys.contains("0"), "⌘0 需保留给打开主界面")
        XCTAssertEqual(Set(hotkeys).count, hotkeys.count)
        let layouts = WindowCommand.allCases.map { WorkspaceCommand.tool(.window($0)) }
        let search = CommandSearch("左上四分屏")
        XCTAssertEqual(search.ranked(layouts) { $0.rank(in: search) }, [.tool(.window(.topLeft))])
        XCTAssertEqual(Set(layouts.map(\.title)).count, layouts.count)
        XCTAssertEqual(WorkspaceCommand.settingsPages.count, PreferencePage.allCases.count)
    }

    func testPermissionGuideOnlyVisitsOutstandingPermissionsAndMatchesMicrophoneState() {
        var state = PermissionState(screen: false, microphone: .notDetermined, accessibility: false)
        XCTAssertEqual(PermissionGuideStep.accessibility.nextMissing(in: state), .screenCapture)
        XCTAssertEqual(PermissionGuideStep.microphone.nextMissing(in: state), .accessibility)
        XCTAssertTrue(PermissionGuideStep.microphone.instructions(for: state).joined().contains("请求"))
        state.screen = true
        state.microphone = .denied
        XCTAssertTrue(PermissionGuideStep.screenCapture.instructions(for: state).isEmpty)
        XCTAssertEqual(PermissionGuideStep.accessibility.nextMissing(in: state), .microphone)
        XCTAssertTrue(PermissionGuideStep.microphone.instructions(for: state).joined().contains("系统设置"))
        state.accessibility = true
        state.microphone = .restricted
        XCTAssertTrue(PermissionGuideStep.microphone.instructions(for: state).joined().contains("限制"))
        XCTAssertNil(PermissionGuideStep.microphone.nextMissing(in: state))
        state.microphone = .authorized
        for step in PermissionGuideStep.allCases {
            XCTAssertNil(step.nextMissing(in: state))
            XCTAssertTrue(step.instructions(for: state).isEmpty)
        }
    }
}
