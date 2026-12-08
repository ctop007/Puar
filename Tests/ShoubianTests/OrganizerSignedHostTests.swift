import AppKit
import ApplicationServices
import CryptoKit
import ScreenCaptureKit
import SQLite3
import XCTest
@testable import Shoubian

extension SignedMenuHostTests {
    @MainActor func testSignedConcurrentNoteAndCompletedHistory() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let appPath = env["SHOUBIAN_ORGANIZER_SIGNED_APP"], let path = env["SHOUBIAN_ORGANIZER_OUTPUT"] else { throw XCTSkip("指定签名包与验收目录后运行") }
        _ = NSApplication.shared
        try require(AXIsProcessTrusted() && CGPreflightPostEventAccess(), "此宿主需要已有的辅助功能及定向事件权限")
        try require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.shoubian.toolbox").isEmpty, "已有 Puar 实例")
        let url = URL(fileURLWithPath: appPath).resolvingSymlinksInPath()
        let bundle = try XCTUnwrap(Bundle(url: url))
        let version = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let digest = try SHA256.hash(data: Data(contentsOf: XCTUnwrap(bundle.executableURL))).map { String(format: "%02x", $0) }.joined()
        let original = version == "1.0.0"
        let output = URL(fileURLWithPath: path).appendingPathComponent(version)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shoubian-desk-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let database = home.appendingPathComponent("Library/Application Support/Shoubian/organizer.sqlite")
        let store = try OrganizerStore(url: database)
        let clipText = (1...9).map { "合成海岸剪贴预览第\($0)行" }.joined(separator: "\n")
        if !original {
            let clips = ClipRepository(url: database.deletingLastPathComponent().appendingPathComponent("clipboard.sqlite"))
            try clips.record(clipText, source: "合成编辑器", now: Date(), days: 7, limit: 200)
        }
        var note = DeskItem(kind: .note, title: String(repeating: "海岸线调查手记潮汐与候鸟，", count: 55), body: "下一次观测定在上午九点。\n" + String(repeating: "记录路径 /合成样本/潮汐观测/秋季/\n", count: 30))
        try store.save(note)
        for i in 1...60 { try store.save(DeskItem(kind: .todo, title: "海岸采样检查第\(i)项")) }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false; config.createsNewApplicationInstance = true
        config.environment = ["CFFIXED_USER_HOME": home.path]
        config.arguments = ["-clipboard.history","NO","-relay.automatic","NO"]
        let run = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        try require(run.bundleURL?.resolvingSymlinksInPath() == url, "没有打开指定应用")
        // A failed assertion can leave this isolated instance inside a modal
        // file panel, where a normal terminate request waits for the user.
        defer { if !run.isTerminated { run.forceTerminate() } }
        let app = AXUIElementCreateApplication(run.processIdentifier)
        func windows() -> [AXUIElement] { value(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
        func control(_ name: String, in window: AXUIElement) -> AXUIElement? {
            first(window) { item in
                [kAXTitleAttribute,kAXDescriptionAttribute,kAXValueAttribute].contains { self.value(item, $0) as? String == name }
            }
        }
        func click(_ name: String, in window: AXUIElement) async throws {
            try await wait("未找到控件 " + name) { control(name, in: window) != nil }
            try require(AXUIElementPerformAction(control(name, in: window)!, kAXPressAction as CFString) == .success, "未能按下 " + name)
            try await Task.sleep(for: .milliseconds(180))
        }
        func key(_ code: CGKeyCode, _ flags: CGEventFlags = [], text: String? = nil) throws {
            for down in [true, false] {
                let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down))
                event.flags = flags
                if down, let text { let units = Array(text.utf16); event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units) }
                event.postToPid(run.processIdentifier)
            }
        }
        func snapshot(_ name: String) async throws {
            guard CGPreflightScreenCaptureAccess() else { return }
            let shared = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let target = try XCTUnwrap(shared.windows.first { $0.owningApplication?.processID == run.processIdentifier && $0.title == "待办与笔记" })
            let filter = SCContentFilter(desktopIndependentWindow: target)
            let options = SCStreamConfiguration(); options.showsCursor = false; options.includeChildWindows = false; options.ignoreShadowsSingleWindow = true
            options.width = Int(target.frame.width * 2); options.height = Int(target.frame.height * 2)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: options)
            try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: output.appendingPathComponent(name + ".png"))
        }
        var steps = [[String: String]]()
        func record(_ step: String, _ result: String) throws {
            steps.append(["version":version, "executableSHA256":digest, "step":step, "result":result]); try JSONSerialization.data(withJSONObject: steps, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("steps.json"), options: .atomic)
        }
        let (command, entry) = try await menuCommand("笔记", app: app, releaseURL: url)
        try require(AXUIElementPerformAction(command, kAXPressAction as CFString) == .success, "无法打开笔记")
        try await wait("管理窗口未打开") { windows().contains { self.value($0,kAXTitleAttribute) as? String == "待办与笔记" } }
        let window = try XCTUnwrap(windows().first { value($0,kAXTitleAttribute) as? String == "待办与笔记" })
        var size = CGSize(width:600,height:380)
        try require(AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,try XCTUnwrap(AXValueCreate(.cgSize,&size))) == .success, "无法调节窗口")
        try await wait("笔记样本未显示") { control("编辑", in: window) != nil }; try await Task.sleep(for:.milliseconds(200))
        try await snapshot("笔记详情"); try record(entry + " → 笔记 → 600 × 380", "打开长标题、30 行正文的合成笔记")
        try await click("编辑", in: window)
        let body = try XCTUnwrap(first(window) { self.value($0,kAXRoleAttribute) as? String == kAXTextAreaRole })
        try require(value(body,kAXValueAttribute) as? String == note.body, "当前编辑器未加载独立资料库中的合成正文")
        try require(AXUIElementSetAttributeValue(body, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success, "输入焦点没有进入正文")
        try key(0, .maskCommand); try await Task.sleep(for:.milliseconds(100)); try key(0,text:"第二位编辑者仍在写的草稿")
        try await wait("合成草稿输入失败") { self.value(body,kAXValueAttribute) as? String == "第二位编辑者仍在写的草稿" }
        note.body = "第一位编辑者已保存的内容"; note.updated = Date(); try store.save(note)
        try await click("保存", in: window)
        if original {
            try await wait("没有复现旧版覆盖行为") { (try? store.items().first { $0.id == note.id }?.body) == "第二位编辑者仍在写的草稿" }
            try record("第二个连接改正文 → 原编辑器保存", "旧版覆盖了先保存的内容")
        } else {
            try await wait("缺少保存副本入口") { control("保存为副本",in:window) != nil }
            try require(try store.items().first { $0.id == note.id }?.body == note.body,"原笔记已被覆盖")
            try await snapshot("笔记冲突")
            let button = try XCTUnwrap(control("保存为副本",in:window))
            func frame(_ element: AXUIElement) throws -> CGRect {
                let position = try XCTUnwrap(value(element,kAXPositionAttribute))
                let size = try XCTUnwrap(value(element,kAXSizeAttribute))
                var origin = CGPoint.zero, extent = CGSize.zero
                try require(AXValueGetValue(position as! AXValue,.cgPoint,&origin) && AXValueGetValue(size as! AXValue,.cgSize,&extent), "控件没有提供位置")
                return CGRect(origin: origin, size: extent)
            }
            let rightInset = try frame(window).maxX - frame(button).maxX
            try record("最小窗口内检查副本按钮边缘", "按钮距窗口右侧 " + String(format:"%.1f pt",rightInset))
            XCTAssertGreaterThanOrEqual(rightInset, 14, "副本按钮被详情栏裁掉")
            try await click("保存为副本",in:window)
            try await wait("没有保住两个正文") { (try? Set(store.items().filter { $0.kind == .note }.map(\.body))) == [note.body,"第二位编辑者仍在写的草稿"] }
            try record("第二个连接改正文 → 原编辑器保存 → 保存为副本", "两个版本保存在独立记录中")
        }
        try await click("待办", in: window)
        let search = try XCTUnwrap(first(window) { self.value($0,kAXRoleAttribute) as? String == kAXTextFieldRole })
        try require(AXUIElementSetAttributeValue(search,kAXFocusedAttribute as CFString,kCFBooleanTrue) == .success,"无法聚焦搜索")
        try key(0,text:"第42项")
        try await wait("检索没有匹配待办") { control("海岸采样检查第42项", in: window) != nil }
        try await click(original ? "完成" : "完成「海岸采样检查第42项」", in: window)
        try await wait("任务没有标记完成") { (try? store.items().filter { $0.completed != nil }.count) == 1 }
        try await click("完成历史", in: window); try await click(original ? "恢复" : "恢复「海岸采样检查第42项」", in: window)
        try await wait("任务没有恢复") { (try? store.items().filter { $0.completed != nil }.count) == 0 }
        try record("60 条待办 → 搜索第42项 → 完成 → 完成历史 → 恢复", "重读合成资料库，指定项目回到未完成")
        let exportMode = env["SHOUBIAN_ORGANIZER_EXPORT"]
        if !original, env["SHOUBIAN_ORGANIZER_DIALOGS"] == "1" || exportMode != nil {
            let verifyImport = env["SHOUBIAN_ORGANIZER_DIALOGS"] == "1"
            if verifyImport {
                try await click("待办", in: window)
                try await click("完成「海岸采样检查第42项」", in: window)
                try await wait("没有出现撤销完成") { control("撤销完成", in: window) != nil }
                try await click("撤销完成", in: window)
                try require(try store.items().first { $0.title == "海岸采样检查第42项" }?.completed == nil, "撤销没有恢复原记录")
                let delete = try XCTUnwrap(control("删除", in: window))
                Task.detached { AXUIElementPerformAction(delete,kAXPressAction as CFString) }
                try await wait("未出现删除确认") { windows().contains { !CFEqual($0,window) && control("取消",in:$0) != nil } }
                let deleteDialog = try XCTUnwrap(windows().first { !CFEqual($0,window) && control("取消",in:$0) != nil })
                try await click("取消",in:deleteDialog)
                try require(try store.items().contains { $0.title == "海岸采样检查第42项" }, "取消后待办消失")
                try record("筛选结果完成 → 撤销 → 删除 → 取消", "唯一匹配项仍为未完成")

            }
            func importMenu() -> AXUIElement? {
                first(window) { candidate in
                    self.labels(candidate).contains("导入与导出") ||
                    [kAXMenuButtonRole,kAXPopUpButtonRole].contains(self.value(candidate,kAXRoleAttribute) as? String ?? "")
                }
            }
            func chooseFileAction(index: Int) async throws {
                _ = run.activate(options: [.activateAllWindows])
                AXUIElementPerformAction(window,kAXRaiseAction as CFString)
                try await wait("待办与笔记未回到前台") { run.isActive }
                try await wait("未找到导入与导出菜单") { importMenu() != nil }
                let sharing = try XCTUnwrap(importMenu())
                Task.detached { AXUIElementPerformAction(sharing,kAXPressAction as CFString) }
                try await Task.sleep(for: .milliseconds(350))
                for _ in 0..<index { try key(125); try await Task.sleep(for:.milliseconds(80)) }
                try key(36)
            }
            var confirmationNames = ["打开","Open"]
            func confirmationButton(_ chooser: AXUIElement) -> AXUIElement? {
                first(chooser) { self.value($0,kAXRoleAttribute) as? String == kAXButtonRole &&
                    confirmationNames.contains(self.value($0,kAXTitleAttribute) as? String ?? "") }
            }
            func chooser() -> AXUIElement? {
                windows().first { !CFEqual($0,window) && self.value($0,kAXRoleAttribute) as? String == kAXWindowRole && confirmationButton($0) != nil }
            }
            func panelKey(_ code: CGKeyCode, _ flags: CGEventFlags = [], text: String? = nil) throws {
                let front = NSWorkspace.shared.frontmostApplication
                try require(chooser() != nil && (front?.processIdentifier == run.processIdentifier ||
                    front?.bundleIdentifier == "com.apple.appkit.xpc.openAndSavePanelService"), "合成文件面板失去焦点")
                for down in [true,false] {
                    let event = try XCTUnwrap(CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down))
                    event.flags = flags
                    if down, let text { let units = Array(text.utf16); event.keyboardSetUnicodeString(stringLength:units.count, unicodeString:units) }
                    event.post(tap:.cghidEventTap)
                }
            }
            func navigate(to target: URL) async throws {
                let system = AXUIElementCreateSystemWide()
                let previous = self.value(system,kAXFocusedUIElementAttribute)
                try panelKey(5,[.maskCommand,.maskShift])
                var pathField: AXUIElement?
                try await wait("前往文件夹未获得路径输入焦点") {
                    guard let node = self.value(system,kAXFocusedUIElementAttribute), CFGetTypeID(node) == AXUIElementGetTypeID() else { return false }
                    if let previous, CFEqual(node,previous) { return false }
                    let element = node as! AXUIElement
                    guard [kAXTextFieldRole,kAXComboBoxRole].contains(self.value(element,kAXRoleAttribute) as? String ?? "") else { return false }
                    pathField = element
                    return true
                }
                try panelKey(0,.maskCommand)
                try panelKey(0,text:target.path)
                func fieldValue() -> String { pathField.flatMap { self.value($0,kAXValueAttribute) as? String } ?? "" }
                try await wait("未读回完整合成路径", detail: {
                    "输入长度 \(fieldValue().count)，预期 \(target.path.count)，目标名称出现 \(fieldValue().contains(target.lastPathComponent))"
                }) {
                    let path = fieldValue()
                    return !path.isEmpty && URL(fileURLWithPath:path).standardizedFileURL.resolvingSymlinksInPath().path == target.standardizedFileURL.resolvingSymlinksInPath().path
                }
                // The panel resolves the typed path asynchronously before Return
                // can accept its suggestion and select the file.
                try await Task.sleep(for:.milliseconds(550))
                try panelKey(36)
            }
            if verifyImport {
                var incoming = note
                incoming.body = "合成归档里的同名记录"; incoming.updated = Date().addingTimeInterval(60)
                let file = home.appendingPathComponent("合成待办笔记.json")
                try JSONEncoder().encode(DeskArchive(items: [incoming])).write(to: file)
                try await chooseFileAction(index:1)
                try await wait("未出现导入文件选择器") { chooser() != nil }
                try await navigate(to:file)
                try await wait("合成文件未选中") {
                    guard let current = chooser(), let button = confirmationButton(current) else { return true }
                    return self.value(button,kAXEnabledAttribute) as? Bool == true
                }
                if let chooser = chooser(), let open = confirmationButton(chooser) {
                    try require(AXUIElementPerformAction(open,kAXPressAction as CFString) == .success,"无法打开合成 JSON")
                }
                try await wait("未出现重名对照") { windows().contains { control("导入 1 条待办与笔记？",in:$0) != nil } }
                let comparison = try XCTUnwrap(windows().first { control("导入 1 条待办与笔记？",in:$0) != nil })
                try require(control("已有记录",in:comparison) != nil && control("导入文件",in:comparison) != nil,"比较缺少来源")
                try await click("导入",in:comparison)
                try await wait("未显示导入结果") { control("已导入 0 条。",in:window) != nil }
                try require(try store.items().first { $0.id == note.id }?.body == note.body, "默认导入覆盖了本机笔记")
                try record("导入与导出 → 导入 JSON → 选择合成文件 → 核对冲突 → 保留本机记录", "本机正文完整，界面提示导入 0 条")

            }

            if let exportMode {
                confirmationNames = ["保存","存储","Save"]
                let fm = FileManager.default
                let batch = UUID().uuidString.prefix(8)
                let goodDir = home.appendingPathComponent("正常导出-" + batch, isDirectory:true)
                let retryDir = home.appendingPathComponent("恢复导出-" + batch, isDirectory:true)
                for dir in [goodDir,retryDir] {
                    let marker = dir.appendingPathComponent("验收标记-" + dir.lastPathComponent, isDirectory:true)
                    try fm.createDirectory(at:marker,withIntermediateDirectories:true)
                }
                func startExport(in dir:URL) async throws -> AXUIElement {
                    try await chooseFileAction(index:2)
                    try await wait("系统保存面板未出现") { chooser() != nil }
                    try await navigate(to:dir)
                    try await wait("未能验证当前目录为指定的临时导出目录") {
                        guard let panel = chooser() else { return false }
                        return self.tree(panel).contains { el in
                            let role = self.value(el,kAXRoleAttribute) as? String
                            let folderPopup = role == kAXPopUpButtonRole && self.labels(el).contains(dir.lastPathComponent)
                            return folderPopup || self.labels(el).contains("验收标记-" + dir.lastPathComponent) ||
                                (self.value(el,kAXURLAttribute) as? URL)?.standardizedFileURL == dir.standardizedFileURL
                        }
                    }
                    return try XCTUnwrap(chooser())
                }
                func save(_ panel:AXUIElement) async throws {
                    try await wait("保存按钮没有转为可用") {
                        guard let button = confirmationButton(panel) else { return false }
                        return self.value(button,kAXEnabledAttribute) as? Bool == true
                    }
                    let button = try XCTUnwrap(confirmationButton(panel))
                    try require(AXUIElementPerformAction(button,kAXPressAction as CFString) == .success,"保存按钮未响应")
                }
                func archive(in dir:URL) -> URL? {
                    (try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil))?.first { $0.pathExtension == "json" }
                }
                let expectedItems = Set(try store.items())
                let backup: URL
                let saved: Data
                if exportMode == "failure" {
                    // Start in the organizer with a known-good prior archive.
                    // A separate run covers Finder's normal post-export reveal.
                    backup = goodDir.appendingPathComponent("已核对的合成备份.json")
                    try store.export(to:backup,markdown:false)
                    saved = try Data(contentsOf:backup)
                } else {
                    let cancelPanel = try await startExport(in:goodDir)
                    let cancelButton = try XCTUnwrap(control("取消",in:cancelPanel) ?? control("Cancel",in:cancelPanel))
                    try require(AXUIElementPerformAction(cancelButton,kAXPressAction as CFString) == .success,"导出取消未响应")
                    try await wait("取消后没有返回编辑器") { chooser() == nil }
                    try require(archive(in:goodDir) == nil,"取消后产生了文件")
                    try record("导入与导出 → 导出 JSON → 选择临时目录 → 取消","保存面板关闭，目录中没有 JSON 文件")

                    try await save(try await startExport(in:goodDir))
                    try await wait("首次导出未生成 JSON") { archive(in:goodDir) != nil }
                    backup = try XCTUnwrap(archive(in:goodDir))
                    saved = try Data(contentsOf:backup)
                    try require(Set(try JSONDecoder().decode(DeskArchive.self,from:saved).checked()) == expectedItems,"首次导出与原资料库不一致")
                    try record("再次导出 JSON → 选择临时目录 → 保存","逐项重读全部 " + String(expectedItems.count) + " 条记录")
                }
                if exportMode != "normal" {
                    let badPanel = try await startExport(in:retryDir)
                    var handle: OpaquePointer?
                    try require(sqlite3_open_v2(database.path,&handle,SQLITE_OPEN_READWRITE,nil) == SQLITE_OK,"无法连接合成资料库")
                    defer { sqlite3_close(handle) }
                    let cleanup = "DELETE FROM records WHERE id='fixture-export-invalid'"
                    defer { sqlite3_exec(handle,cleanup,nil,nil,nil) }
                    try require(sqlite3_exec(handle,"INSERT INTO records(id,payload) VALUES ('fixture-export-invalid',x'FF')",nil,nil,nil) == SQLITE_OK,"无法加入合成故障记录")
                    try await save(badPanel)
                    func failure() -> AXUIElement? {
                        first(window) { self.labels($0).contains("导出失败，可重新选择位置。") }
                    }
                    try await wait("损坏源记录未带来导出失败提示") { failure() != nil }
                    try require(archive(in:retryDir) == nil && Data(contentsOf:backup) == saved,"失败后留下半份文件或改写了旧备份")
                    try await snapshot("导出失败")
                    try record("保存面板打开 → 临时库加入单条损坏记录 → 保存","原窗口提示导出失败，新目录没有半份文件，原 JSON 逐字节不变")
                    try require(sqlite3_exec(handle,cleanup,nil,nil,nil) == SQLITE_OK,"未能移除合成故障记录")
                    try await save(try await startExport(in:retryDir))
                    try await wait("重试后未写出归档") { archive(in:retryDir) != nil }
                    let retried = try Data(contentsOf:XCTUnwrap(archive(in:retryDir)))
                    try require(Set(try JSONDecoder().decode(DeskArchive.self,from:retried).checked()) == expectedItems,"重试少写或改写了记录")
                    let stale = failure() != nil
                    try await snapshot("导出重试")
                    try record("移除合成故障记录 → 同窗口导出 JSON → 保存 → 重读",stale ? "文件完整；旧失败提示仍留在窗口" : "文件完整，窗口已清除失败提示")
                    XCTAssertFalse(stale,"已经成功导出，窗口仍显示上一次失败提示")
                }
            }
        }
        if !original, env["SHOUBIAN_CLIPBOARD_MENU_PREVIEW"] == "1" {
            let close = try XCTUnwrap(value(window,kAXCloseButtonAttribute))
            try require(CFGetTypeID(close) == AXUIElementGetTypeID() &&
                AXUIElementPerformAction(close as! AXUIElement,kAXPressAction as CFString) == .success, "无法关闭待办与笔记")
            try await wait("上一窗尚未关闭") { !windows().contains { CFEqual($0,window) } }
            let (entryButton, source) = try await menuCommand("快捷剪贴板", app: app, releaseURL: url)
            try require(AXUIElementPerformAction(entryButton,kAXPressAction as CFString) == .success, "菜单未打开剪贴板")
            func popup() -> AXUIElement? { windows().first { self.value($0,kAXTitleAttribute) as? String == "快捷剪贴板" } }
            try await wait("面板没有读到隔离样本") {
                popup().flatMap { self.first($0) { self.labels($0).contains("合成海岸剪贴预览第1行") } } != nil
            }
            try key(49)
            try await wait("空格没有显示完整九行") {
                windows().first { self.value($0,kAXTitleAttribute) as? String == "文本预览" }.flatMap { self.first($0) { self.value($0,kAXRoleAttribute) as? String == kAXTextAreaRole && self.value($0,kAXValueAttribute) as? String == clipText } } != nil
            }
            try key(53)
            try await wait("Esc 没有收起全文") {
                guard let panel = popup(), !windows().contains(where: { self.value($0,kAXTitleAttribute) as? String == "文本预览" }) else { return false }
                return self.first(panel) { self.value($0,kAXRoleAttribute) as? String == kAXTableRole } != nil
            }
            try key(53)
            try await wait("第二次 Esc 没有关面板") { popup() == nil }
            try record(source + " → 快捷剪贴板 → 空格 → Esc → Esc", "从最终应用读到临时库的九行原文，收起预览后关闭面板")
        }
        try require(run.terminate(), "应用未接收退出"); try await wait("应用未正常退出") { run.isTerminated }
    }
}
