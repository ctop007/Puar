import AppKit
import XCTest

/// Uses a separate NSApplication event loop for the system save panel and SwiftUI confirmation.
final class CaptureApplicationTests: XCTestCase {
    @MainActor func testSystemSaveAndBatchPinConfirmation() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let bundle = env["SHOUBIAN_CAPTURE_APP"], let result = env["SHOUBIAN_CAPTURE_ROUND"] else {
            throw XCTSkip("通过合成捕捉应用专项运行")
        }
        let helper = SignedMenuHostTests(), fm = FileManager.default
        let appURL = URL(fileURLWithPath: bundle).resolvingSymlinksInPath()
        let id = "com.shoubian.fixture.Capture"
        try helper.require(Bundle(url: appURL)?.bundleIdentifier == id && AXIsProcessTrusted(), "测试应用标识或宿主 AX 不符合条件")
        let work = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("cap-" + UUID().uuidString.prefix(10), isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let marker = "验收标记-" + work.lastPathComponent
        try fm.createDirectory(at:work.appendingPathComponent(marker),withIntermediateDirectories:false)
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = [work.path]; config.activates = true; config.createsNewApplicationInstance = true
        let run = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        try helper.require(run.bundleURL?.resolvingSymlinksInPath() == appURL, "启动了错误的宿主")
        func stopFixture() {
            run.terminate()
            let deadline = Date().addingTimeInterval(1)
            while !run.isTerminated && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
            // A remote save sheet can defer a quit event even after the test has ended.
            if !run.isTerminated { run.forceTerminate() }
        }
        defer { stopFixture() }
        let app = AXUIElementCreateApplication(run.processIdentifier)
        func windows() -> [AXUIElement] { helper.value(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
        func window(_ title: String) -> AXUIElement? {
            windows().first { (helper.value($0, kAXTitleAttribute) as? String)?.hasPrefix(title) == true }
        }
        func state() -> [String: Any] {
            guard let data = try? Data(contentsOf: work.appendingPathComponent("state.json")),
                  let info = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
                  info["pid"] as? Int32 == run.processIdentifier else { return [:] }
            return info
        }
        func press(_ node: AXUIElement) throws {
            let label = helper.labels(node)
            let response = AXUIElementPerformAction(node, kAXPressAction as CFString)
            if response == .success || response == .cannotComplete { return }
            // Some SwiftUI alert actions destroy their AX node during delivery.
            // Each call below verifies the resulting window or persisted state.
            if helper.value(node, kAXRoleAttribute) == nil { return }
            throw NSError(domain:"CaptureFixture",code:Int(response.rawValue),
                userInfo:[NSLocalizedDescriptionKey:"无法按下 " + label])

        }
        func labeled(_ name: String, in root: AXUIElement) -> AXUIElement? {
            helper.first(root) { (helper.value($0,kAXRoleAttribute) as? String == kAXButtonRole) && helper.labels($0).contains(name) }
        }
        func attached(_ owner: AXUIElement) -> AXUIElement? {
            helper.first(owner) { helper.value($0, kAXRoleAttribute) as? String == kAXSheetRole }
        }
        try await helper.wait("标注与两张贴图没有建立") { state()["edited"] as? Bool == true && state()["pinCount"] as? Int == 2 && window("截图标注") != nil }
        let target = URL(fileURLWithPath: result, isDirectory: true)
        var report: [String:Any] = ["scope":"独立 AppKit 合成宿主，编入本轮生产捕捉文件，XCTest 跨进程 AXPress", "pinCountBefore":2]
        var actions = ["编辑合成原图，创建两张独立贴图"]
        func record() throws {
            report["actions"] = actions
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted,.sortedKeys])
                .write(to: target.appendingPathComponent("system-actions.json"), options: .atomic)
        }
        let manager = try XCTUnwrap(windows().first { helper.value($0, kAXTitleAttribute) as? String == "贴图" })
        AXUIElementPerformAction(manager,kAXRaiseAction as CFString)
        for name in ["取消", "全部关闭"] {
            try await Task.sleep(for: .milliseconds(200))
            let all = try XCTUnwrap(labeled("关闭全部贴图", in: manager))
            try press(all)
            var confirmation: AXUIElement?
            try await helper.wait("贴图关闭确认未出现") {
                confirmation = attached(manager) ?? windows().first { labeled("全部关闭", in: $0) != nil }
                return confirmation != nil
            }
            try await Task.sleep(for: .milliseconds(550))
            let dialog = try XCTUnwrap(confirmation)
            let matches = helper.tree(dialog).filter { helper.value($0,kAXRoleAttribute) as? String == kAXButtonRole && helper.labels($0).contains(name) }
            func supportsPress(_ button: AXUIElement) -> Bool {
                var names: CFArray?
                AXUIElementCopyActionNames(button, &names)
                return (names as? [String])?.contains(kAXPressAction) == true
            }
            if name == "取消", !matches.isEmpty {
                for down in [true,false] {
                    let event = try XCTUnwrap(CGEvent(keyboardEventSource:nil,virtualKey:53,keyDown:down))
                    event.postToPid(run.processIdentifier)
                }
            } else if let button = matches.first(where: supportsPress) {
                try press(button)
            } else {
                let details = helper.tree(dialog).filter { helper.value($0,kAXRoleAttribute) as? String == kAXButtonRole }.map { node in
                    var pid: pid_t = 0, names: CFArray?
                    AXUIElementGetPid(node,&pid); AXUIElementCopyActionNames(node,&names)
                    return helper.labels(node) + " " + String(pid) + " " + String(describing: names) +
                        " 有位置 " + String(helper.value(node,kAXPositionAttribute) != nil)
                }
                XCTFail("原生确认控件没有提供动作 " + details.joined(separator: " / ")); return
            }
            let expected = name == "取消" ? 2 : 0
            try await helper.wait("批量操作后的两张贴图计数不符") {
                state()["pinCount"] as? Int == expected && state()["visiblePins"] as? Int == expected &&
                    windows().allSatisfy { labeled("全部关闭", in: $0) == nil }
            }
            actions.append("打开批量关闭确认，按" + name)
            report[name == "取消" ? "pinCountAfterCancel" : "pinCountAfterConfirmation"] = expected
            try record()
        }
        let editor = try XCTUnwrap(window("截图标注"))
        AXUIElementPerformAction(editor,kAXRaiseAction as CFString)
        let save = try XCTUnwrap(labeled("存为 PNG", in: editor))
        try press(save)
        try await helper.wait("未定位到隔离文件夹的保存表单") { state()["sheetReady"] as? Bool == true && attached(editor) != nil }
        let sheet = try XCTUnwrap(attached(editor))
        func showsTestDirectory() -> Bool {
            helper.tree(sheet).contains { node in
                let folder = helper.value(node,kAXRoleAttribute) as? String == kAXPopUpButtonRole && helper.labels(node).contains(work.lastPathComponent)
                return folder || helper.labels(node).contains(marker) || (helper.value(node,kAXURLAttribute) as? URL)?.standardizedFileURL == work.standardizedFileURL
            }
        }
        // Resolve the destination in the file service itself; the client-side
        // NSSavePanel properties can update before the remote form catches up.
        func formKey(_ key: CGKeyCode, _ flags: CGEventFlags = [], text: String? = nil) throws {
            let front = NSWorkspace.shared.frontmostApplication
            try helper.require(attached(editor) != nil && (front?.processIdentifier == run.processIdentifier ||
                front?.bundleIdentifier == "com.apple.appkit.xpc.openAndSavePanelService"), "测试保存表单已失焦，按键 \(key)，前台 \(front?.bundleIdentifier ?? "未知")，表单 \(attached(editor) != nil)")
            for down in [true, false] {
                let e = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down))
                e.flags = flags
                if down, let text {
                    let units = Array(text.utf16)
                    e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                }
                e.post(tap: .cghidEventTap)
            }
        }
        func navigateToTestDirectory() async throws {
            let system = AXUIElementCreateSystemWide()
            let previous = helper.value(system,kAXFocusedUIElementAttribute)
            try formKey(5, [.maskCommand, .maskShift])
            func pathField() -> AXUIElement? {
                guard let node = helper.value(system,kAXFocusedUIElementAttribute), CFGetTypeID(node) == AXUIElementGetTypeID() else { return nil }
                if let previous, CFEqual(node,previous) { return nil }
                let field = node as! AXUIElement
                guard [kAXTextFieldRole, kAXComboBoxRole].contains(helper.value(field,kAXRoleAttribute) as? String ?? "") else { return nil }
                var owner: pid_t = 0; AXUIElementGetPid(field, &owner)
                guard owner == run.processIdentifier || NSRunningApplication(processIdentifier: owner)?.bundleIdentifier == "com.apple.appkit.xpc.openAndSavePanelService" else { return nil }
                return field
            }
            try await Task.sleep(for: .milliseconds(220))
            try await helper.wait("路径输入框未获得焦点") { pathField() != nil }
            let field = try XCTUnwrap(pathField())
            try formKey(0,.maskCommand); try formKey(0,text:work.path)
            try await helper.wait("未读回完整隔离路径") {
                guard let name = helper.value(field,kAXValueAttribute) as? String, !name.isEmpty else { return false }
                return URL(fileURLWithPath:name).standardizedFileURL.resolvingSymlinksInPath().path == work.standardizedFileURL.resolvingSymlinksInPath().path
            }
            try await Task.sleep(for: .milliseconds(550)); try formKey(36)
        }
        for _ in 0..<12 where !showsTestDirectory() { try await Task.sleep(for: .milliseconds(80)) }
        if !showsTestDirectory() {
            run.activate(options: [])
            try await helper.wait("测试应用未获得保存面板焦点") {
                let front = NSWorkspace.shared.frontmostApplication
                return front?.processIdentifier == run.processIdentifier || front?.bundleIdentifier == "com.apple.appkit.xpc.openAndSavePanelService"
            }
            try await navigateToTestDirectory()
        }
        try await helper.wait("文件服务未展示带有唯一标记的临时目录") { showsTestDirectory() }
        let entered = try XCTUnwrap(helper.tree(sheet).first { node in
            guard helper.value(node,kAXRoleAttribute) as? String == kAXTextFieldRole,
                  let value = helper.value(node,kAXValueAttribute) as? String else { return false }
            let stem = (value as NSString).deletingPathExtension
            return stem.range(of: #"^Puar 截图_\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}(_\d+)?$"#, options: .regularExpression) != nil
        })
        let filename = (try XCTUnwrap(helper.value(entered,kAXValueAttribute) as? String) as NSString).deletingPathExtension
        try helper.require(!fm.fileExists(atPath: work.appendingPathComponent(filename + ".png").path), "意外出现已存在的同名文件")
        var saveButton: AXUIElement?
        try await helper.wait("系统表单没有可用保存按钮", detail: {
            helper.tree(sheet).filter { helper.value($0, kAXRoleAttribute) as? String == kAXButtonRole }.map {
                helper.labels($0) + " enabled=" + String(describing: helper.value($0,kAXEnabledAttribute))
            }.joined(separator: " / ")
        }) {
            if let preferred = helper.value(sheet, kAXDefaultButtonAttribute), CFGetTypeID(preferred) == AXUIElementGetTypeID() {
                saveButton = (preferred as! AXUIElement)
            } else {
                saveButton = helper.tree(sheet).first { node in
                    guard helper.value(node, kAXRoleAttribute) as? String == kAXButtonRole,
                          (helper.value(node,kAXEnabledAttribute) as? Bool) != false else { return false }
                    return ["保存", "存储", "Save"].contains(helper.value(node, kAXTitleAttribute) as? String ?? "") ||
                        ["保存", "存储", "Save"].contains(helper.value(node, kAXDescriptionAttribute) as? String ?? "")
                }
            }
            return saveButton != nil
        }
        try press(try XCTUnwrap(saveButton))
        let file = work.appendingPathComponent(filename + ".png")
        try await helper.wait("系统按钮按下后未写入或未解除未保存标志", detail: {
            let files = (try? fm.contentsOfDirectory(atPath: work.path)) ?? []
            let controls = helper.tree(editor).filter { helper.value($0, kAXRoleAttribute) as? String == kAXButtonRole }.map { helper.labels($0) }
            return "按钮 " + helper.labels(saveButton!) + " 状态 " + String(describing: state()) + " 文件 " + files.joined(separator: " / ") + " 控件 " + controls.joined(separator: " / ")
        }) { state()["edited"] as? Bool == false && fm.fileExists(atPath: file.path) }
        let bytes = try Data(contentsOf: file)
        let pixels = try XCTUnwrap(NSBitmapImageRep(data: bytes))
        XCTAssertEqual(pixels.pixelsWide, 640); XCTAssertEqual(pixels.pixelsHigh, 320)
        var redCount = 0
        for y in stride(from: 0, to: pixels.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: pixels.pixelsWide, by: 2) {
                if let c = pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.redComponent > 0.7 && c.blueComponent < 0.6 { redCount += 1 }
            }
        }
        XCTAssertGreaterThan(redCount, 30)
        try bytes.write(to: target.appendingPathComponent("system-saved.png"), options: .atomic)
        report["defaultFilename"] = file.lastPathComponent
        report["pngSize"] = [pixels.pixelsWide, pixels.pixelsHigh]
        report["everySecondPixelRedSamples"] = redCount
        report["pngBytes"] = bytes.count
        report["savedFlagCleared"] = true
        actions += ["原生面板前往隔离目录","核对系统默认 PNG 名称及目录中的唯一标记","按系统保存按钮","回读并逐隔行采样 PNG"]
        try record()
        try await helper.wait("保存后选区未关闭") { state()["editorVisible"] as? Bool == false }
        actions.append("保存后原位标注结束")
        try record()
    }
}
