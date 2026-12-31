import AppKit
import ApplicationServices
import CryptoKit
import ScreenCaptureKit
import SystemConfiguration
import XCTest

/// Exercises the packaged executable through its public UI from a separate XCTest process.
final class SignedMenuHostTests: XCTestCase {
    @MainActor
    func testMenuOpensClipboardAndEscapeReturnsToEditor() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let staged = env["SHOUBIAN_SIGNED_MENU_APP"],
              let synthetic = env["SHOUBIAN_SIGNED_MENU_EDITOR"],
              let destination = env["SHOUBIAN_SIGNED_MENU_EVIDENCE"] else {
            throw XCTSkip("使用 script/verify_signed_menu.sh 运行签名包跨进程验收。")
        }
        let releaseURL = URL(fileURLWithPath: staged).resolvingSymlinksInPath()
        let editorURL = URL(fileURLWithPath: synthetic).resolvingSymlinksInPath()
        let releaseID = "com.tiwei.puar"
        try require(Bundle(url: releaseURL)?.bundleIdentifier == releaseID, "正式应用标识错误")
        try require(Bundle(url: editorURL)?.bundleIdentifier == "com.shoubian.fixture.ClipboardEditor", "夹具标识错误")
        try require(NSRunningApplication.runningApplications(withBundleIdentifier: releaseID).isEmpty, "已有同标识实例正在运行")
        try require(AXIsProcessTrusted() && CGPreflightPostEventAccess(), "此 XCTest 宿主缺少 AX 或定向键盘事件权限")
        let home = editorURL.deletingLastPathComponent().appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let generalBefore = NSPasteboard.general.changeCount
        let editorConfig = NSWorkspace.OpenConfiguration()
        editorConfig.arguments = [home.path, board.name.rawValue]
        editorConfig.activates = true
        editorConfig.createsNewApplicationInstance = true
        let editor = try await NSWorkspace.shared.openApplication(at: editorURL, configuration: editorConfig)
        defer { try? Data().write(to: home.appendingPathComponent("exit")); editor.terminate() }
        func isEditorFocused() -> Bool {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == editor.processIdentifier,
                  let data = try? Data(contentsOf: home.appendingPathComponent("state.json")),
                  let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            return state["pid"] as? Int32 == editor.processIdentifier && state["appActive"] as? Bool == true &&
                state["key"] as? Bool == true && state["firstResponder"] as? Bool == true && state["text"] as? String == "会议链接："
        }
        try await wait("合成编辑器未就绪") { isEditorFocused() }
        let releaseConfig = NSWorkspace.OpenConfiguration()
        releaseConfig.activates = false
        releaseConfig.createsNewApplicationInstance = true
        releaseConfig.environment = ["CFFIXED_USER_HOME": home.path]
        releaseConfig.arguments = ["-clipboard.history", "NO", "-relay.automatic", "NO"]
        try require(NSRunningApplication.runningApplications(withBundleIdentifier: releaseID).isEmpty, "启动前已有正式包进程")
        let observationInterval = 10
        func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
        func milliseconds(_ start: TimeInterval, _ end: TimeInterval) -> Double {
            ((end - start) * 100_000).rounded() / 100
        }
        let launchStarted = now()
        let release = try await NSWorkspace.shared.openApplication(at: releaseURL, configuration: releaseConfig)
        defer { release.terminate() }
        try require(release.bundleURL?.resolvingSymlinksInPath() == releaseURL, "Launch Services 返回了其他应用")
        try await wait("正式应用未完成启动", pollMilliseconds: observationInterval) { release.isFinishedLaunching }
        let app = AXUIElementCreateApplication(release.processIdentifier)
        func windows() -> [AXUIElement] { value(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
        let (button, entry) = try await menuCommand("快捷剪贴板", app: app, releaseURL: releaseURL,
                                                     pollMilliseconds: observationInterval)
        try require(value(button,kAXEnabledAttribute) as? Bool == true, "菜单中的快捷剪贴板未启用")
        let menuReady = now()
        try require(isEditorFocused(), "打开菜单后合成编辑器失去焦点")
        let pressStarted = now()
        try require(AXUIElementPerformAction(button,kAXPressAction as CFString) == .success, "菜单中的快捷剪贴板无法激活")
        func popup() -> AXUIElement? { windows().first { self.value($0,kAXTitleAttribute) as? String == "快捷剪贴板" } }
        try await wait("快捷剪贴板窗口或停用历史空态未出现", pollMilliseconds: observationInterval) {
            guard let p = popup() else { return false }
            return self.first(p) { self.labels($0).contains("剪贴板历史已关闭") } != nil
        }
        let emptyStateObserved = now()
        try require(!release.isTerminated && release.bundleURL?.resolvingSymlinksInPath() == releaseURL, "正式应用已退出")
        let escapeStarted = now()
        for down in [true,false] {
            let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down))
            event.postToPid(release.processIdentifier)
        }
        try await wait("Esc 后仍有剪贴板窗口或未归焦", pollMilliseconds: observationInterval) { popup() == nil && isEditorFocused() }
        let editorRestored = now()
        let unchanged = NSPasteboard.general.changeCount == generalBefore
        try require(unchanged, "运行期间系统剪贴板变更计数发生变化")
        let executable = try XCTUnwrap(Bundle(url: releaseURL)?.executableURL)
        let digest = try SHA256.hash(data: Data(contentsOf: executable)).map { String(format: "%02x",$0) }.joined()
        let coldLaunch: [String: Any] = [
            "samples": 1, "processAbsentAtStart": true, "editorReadyBeforeLaunch": true,
            "systemCachesFlushed": false, "physicalHotkeyUsed": false,
            "actionDriver": "已获 AX 及事件投递权限的独立 XCTest 通过菜单按钮 AXPress，Esc 仅投递到正式包 PID",
            "observation": "单调时钟实测，包含 Launch Services、AX 查询和轮询；焦点由合成编辑器每 50 ms 上报",
            "observerPollMilliseconds": observationInterval,
            "launchToMenuCommandReadyMs": milliseconds(launchStarted, menuReady),
            "menuPressToEmptyStateMs": milliseconds(pressStarted, emptyStateObserved),
            "launchToEmptyStateMs": milliseconds(launchStarted, emptyStateObserved),
            "escapeToClosedAndEditorFocusedMs": milliseconds(escapeStarted, editorRestored),
            "launchToClosedAndEditorFocusedMs": milliseconds(launchStarted, editorRestored)
        ]
        let report: [String: Any] = ["entry": entry, "menuCommand": "快捷剪贴板", "popupTitle": "快捷剪贴板",
            "coldLaunch": coldLaunch,
            "emptyState": "剪贴板历史已关闭", "defaultHistoryDisabledLaunchArgument": true,
            "foregroundEditorPreservedAtMenu": true, "dismissal": "Esc 仅投递到正式包进程", "popupClosed": true,
            "returnedToOriginalEditorFirstResponder": true, "syntheticTextUnchanged": true,
            "generalPasteboardChangeCountUnchanged": unchanged, "bundleIdentifier": releaseID,
            "executableSHA256": digest, "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
            "timestamp": ISO8601DateFormatter().string(from: Date())]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted,.sortedKeys]).write(to: URL(fileURLWithPath: destination), options: .atomic)
        try require(release.terminate(),"无法退出本次正式包")
        try await wait("正式包未正常退出") { release.isTerminated && NSRunningApplication.runningApplications(withBundleIdentifier:releaseID).isEmpty }
    }

    @MainActor
    func testMenuOpensLocalDirectProxyAndReleasesIt() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let staged = env["SHOUBIAN_SIGNED_MENU_APP"],
              let sampler = env["SHOUBIAN_SIGNED_PROXY_SAMPLER"], let dest = env["SHOUBIAN_SIGNED_PROXY_EVIDENCE"] else {
            throw XCTSkip("使用 script/verify_signed_menu.sh --proxy 运行。")
        }
        _ = NSApplication.shared
        let bundleID = env["SHOUBIAN_SIGNED_PROXY_BUNDLE_ID"] ?? "com.tiwei.puar"
        try require(bundleID == "com.tiwei.puar" || bundleID.hasPrefix("com.shoubian.fixture.menuproxy."), "未知的测试包标识")
        let appURL = URL(fileURLWithPath:staged).resolvingSymlinksInPath()
        let core = env["SHOUBIAN_SIGNED_PROXY_CORE"] ?? appURL.appendingPathComponent("Contents/Helpers/mihomo").path
        let home = appURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("proxy-home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try require(Bundle(url:appURL)?.bundleIdentifier == bundleID, "未知的正式应用")
        try require(NSRunningApplication.runningApplications(withBundleIdentifier:bundleID).isEmpty,"已有正式应用在运行")
        try require(AXIsProcessTrusted(), "XCTest 缺少 UI 辅助功能权限")
        let port = try number("/usr/bin/python3", ["-I","-c",
            "import socket\ns=socket.socket()\ns.bind(('127.0.0.1',0))\nprint(s.getsockname()[1])"])
        let proxiesBefore = try XCTUnwrap(SCDynamicStoreCopyProxies(nil)) as NSDictionary
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false; config.createsNewApplicationInstance = true
        config.environment = ["CFFIXED_USER_HOME":home.path]
        config.arguments = ["-clipboard.history","NO","-relay.automatic","NO","-relay.access","仅本地端口",
                            "-relay.route","规则","-relay.port",String(port),"-relay.probeURL","https://127.0.0.1"]
        if let external = env["SHOUBIAN_SIGNED_PROXY_CORE"] { config.arguments += ["-relay.core", external] }
        let release = try await NSWorkspace.shared.openApplication(at:appURL,configuration:config)
        try require(release.bundleURL?.resolvingSymlinksInPath() == appURL,"Launch Services 返回了其他应用")
        defer { release.terminate() }
        try await Task.sleep(for:.milliseconds(500))
        let app = AXUIElementCreateApplication(release.processIdentifier)
        let (shortcut,entry) = try await menuCommand("网络代理",app:app,releaseURL:appURL)
        try require(AXUIElementPerformAction(shortcut,kAXPressAction as CFString) == .success,"网络代理命令未响应")
        func windows() -> [AXUIElement] { value(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
        func control(_ name: String, in w: AXUIElement?) -> AXUIElement? {
            guard let w else { return nil }
            return first(w) { node in
                guard [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].contains(where: {
                    self.value(node, $0) as? String == name
                }) else { return false }
                var actions: CFArray?
                return AXUIElementCopyActionNames(node, &actions) == .success &&
                    (actions as? [String])?.contains(kAXPressAction) == true
            }
        }
        func text(in w: AXUIElement?) -> String { w.map { tree($0).map(labels).joined(separator: "|") } ?? "" }
        func dashboard() -> AXUIElement? { windows().first { control("打开网络代理", in: $0) != nil } }
        func window() -> AXUIElement? {
            // 工作台重用同一窗口。按页面实际分页定位，兼容场景恢复时的窗口标题。
            let candidates = windows()
            return candidates.first { value($0, kAXTitleAttribute) as? String == "网络代理" } ??
                candidates.first { control("订阅", in: $0) != nil && control("日志", in: $0) != nil }
        }
        func visibleText() -> String { text(in: window()) }
        func button(_ name: String) -> AXUIElement? { control(name, in: window()) }
        func press(_ name: String, in w: AXUIElement?) throws {
            let element = try XCTUnwrap(control(name, in: w), "没有可操作的「" + name + "」")
            try require(AXUIElementPerformAction(element, kAXPressAction as CFString) == .success, name + "未响应")
        }
        try await wait("未从菜单打开代理仪表", detail: { windows().map { text(in: $0) }.joined(separator: "|") }) {
            guard let panel = dashboard() else { return false }
            let labels = text(in: panel)
            return ["上传", "下载", "本次流量", "启用代理", "规则", "全局", "直连"].allSatisfy(labels.contains)
        }
        try press("直连", in: dashboard())
        try press("启用代理", in: dashboard())
        try await wait("仪表没有显示本机直连的真实采样", detail: { text(in: dashboard()) }) {
            let labels = text(in: dashboard())
            return labels.contains("直连") && labels.contains("B/s") && labels.contains("↓")
        }
        let sessionRoot = home.appendingPathComponent("Library/Application Support/Shoubian/Proxy")
        let sessions = try FileManager.default.contentsOfDirectory(at:sessionRoot,includingPropertiesForKeys:nil).filter { $0.lastPathComponent.hasPrefix("session-") }
        try require(sessions.count == 1,"会话未落在临时用户目录")
        let session = sessions[0]
        try require((SCDynamicStoreCopyProxies(nil) as NSDictionary?) == proxiesBefore,"连接后系统代理发生变化")
        let proxyResult = try output("/usr/bin/python3", ["-I","-c",Self.loopbackClient,String(port)])
        try require(proxyResult == "shoubian-loopback-origin","受控请求未通过本地混合端口返回")
        var displayedTotals = ""
        try await wait("回环请求后的流量统计没有增长", detail: { text(in: dashboard()) }) {
            guard let panel = dashboard() else { return false }
            displayedTotals = self.tree(panel).flatMap { element in
                [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].compactMap { self.value(element, $0) as? String }
            }.first { $0.contains("↓") && $0.contains("↑") && $0.contains("KB") && !$0.contains("/s") } ?? ""
            return !displayedTotals.isEmpty
        }
        try press("打开网络代理", in: dashboard())
        try await wait("仪表没有打开已连接的工作台代理页面", detail: visibleText) {
            let text = visibleText()
            return text.contains("仅本地端口") && text.contains("直连") && button("断开连接") != nil
        }
        let appPID = release.processIdentifier
        let watcher = try number("/usr/bin/pgrep",["-P",String(appPID)])
        let child = try number("/usr/bin/pgrep",["-P",String(watcher)])
        let executable = try XCTUnwrap(Bundle(url:appURL)?.executableURL)
        let watcherExecutable = try output("/bin/ps",["-o","comm=","-p",String(watcher)])
        let childExecutable = try output("/bin/ps",["-o","comm=","-p",String(child)])
        try require(URL(fileURLWithPath:watcherExecutable).resolvingSymlinksInPath().path == executable.resolvingSymlinksInPath().path &&
                    URL(fileURLWithPath:childExecutable).resolvingSymlinksInPath().path == URL(fileURLWithPath:core).resolvingSymlinksInPath().path,
                    "进程树中的看护或核心不是指定可执行文件")
        var footprints = [[Double](),[Double](),[Double]()]
        for _ in 0..<5 {
            for (i,pid) in [Int(appPID),watcher,child].enumerated() {
                let stats = try output(sampler,[String(pid)]).split(separator:" ")
                let bytes = try XCTUnwrap(stats.first.flatMap { Double($0) })
                footprints[i].append(bytes/1_048_576)
            }
            try await Task.sleep(for:.milliseconds(200))
        }
        func openTab(_ name: String) throws { try press(name, in: window()) }
        try openTab("规则")
        try await wait("未显示规则与最近连接分页", detail: visibleText) { button("最近连接") != nil }
        try openTab("最近连接")
        try await wait("请求目标没有出现在最近连接中", detail: visibleText) {
            visibleText().contains("127.0.0.1") && button("添加规则") != nil
        }
        let expectedEvents = ["正在验证核心与端口", "本机端口已连接"]
        try openTab("日志")
        var logRows = [String]()
        try await wait("日志页没有显示来自本次连接的完整事件", detail: visibleText) {
            guard let w = window(), let copy = button("复制日志"),
                  self.value(copy,kAXEnabledAttribute) as? Bool == true else { return false }
            let texts = self.tree(w).flatMap { node in
                [kAXValueAttribute,kAXTitleAttribute,kAXDescriptionAttribute].compactMap { self.value(node,$0) as? String }
            }
            logRows = texts.flatMap { $0.components(separatedBy: .newlines) }.filter { line in
                expectedEvents.contains { line.hasSuffix($0) }
            }
            return expectedEvents.allSatisfy { event in logRows.contains { $0.hasSuffix(event) } }
        }
        if let path = env["SHOUBIAN_SIGNED_PROXY_LOG_IMAGE"] {
            let actualTitle = try XCTUnwrap(value(try XCTUnwrap(window()), kAXTitleAttribute) as? String)
            try await captureWindow(pid: release.processIdentifier, title: actualTitle, at: URL(fileURLWithPath: path))
        }
        try openTab("连接")
        try await wait("日志返回后未找到断开连接", detail: visibleText) { button("断开连接") != nil }
        let disconnect = try XCTUnwrap(button("断开连接"))
        try require(AXUIElementPerformAction(disconnect,kAXPressAction as CFString) == .success,"断开按钮未响应")
        try await wait("看护、核心或会话目录仍存在",detail:visibleText) {
            button("连接") != nil && kill(Int32(watcher),0) != 0 && kill(Int32(child),0) != 0 && !FileManager.default.fileExists(atPath:session.path)
        }
        try require((SCDynamicStoreCopyProxies(nil) as NSDictionary?) == proxiesBefore,"断开后系统代理发生变化")
        let closed = try number("/usr/bin/python3",["-I","-c","import socket,sys\ns=socket.socket()\nprint(s.connect_ex(('127.0.0.1',int(sys.argv[1]))))",String(port)])
        try require(closed == ECONNREFUSED,"断开后端口仍在服务")
        let roles = ["application","watcher","mihomo"]
        var metrics = [String:Any]()
        for (i,role) in roles.enumerated() {
            metrics[role] = ["samplesMiB":footprints[i],"medianMiB":footprints[i].sorted()[2]]
        }
        let digest = try SHA256.hash(data:Data(contentsOf:executable)).map { String(format:"%02x",$0) }.joined()
        let version = try output(core,["-v"]).components(separatedBy:.newlines).first ?? ""
        let record: [String:Any] = ["timestamp":ISO8601DateFormatter().string(from:Date()),"executableSHA256":digest,"coreVersion":version,
            "entry":entry,"menuCommand":"网络代理","testedBundleID":bundleID,"dashboardTotals":displayedTotals,
            "originalExecutableSHA256":env["SHOUBIAN_SIGNED_PROXY_ORIGINAL_SHA"] ?? digest,
            "workspaceEntry":"打开网络代理","recentConnection":"127.0.0.1","access":"仅本地端口","route":"直连","mixedPort":port,
            "originResponse":proxyResult,"systemProxyUnchangedAtConnectAndDisconnect":true,
            "closedPortAfterDisconnect":true,"watcherAndCoreExited":true,"sessionRemoved":true,"networkTarget":"127.0.0.1",
            "connectionLogRows":logRows, "returnedFromLogToConnectionPage":true, "copyLogButtonEnabled":true,
            "physicalFootprint":metrics,"measurement":"连接后单次会话，按进程调用 proc_pid_rusage，连续 5 次"]
        let close = try XCTUnwrap(value(try XCTUnwrap(window()), kAXCloseButtonAttribute)) as! AXUIElement
        try require(AXUIElementPerformAction(close, kAXPressAction as CFString) == .success, "工作台未响应关闭")
        try await wait("代理工作台仍然可见") { window() == nil }
        release.terminate()
        try await wait("测试副本未正常退出") { release.isTerminated }
        try JSONSerialization.data(withJSONObject:record,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:dest),options:.atomic)
    }

    @MainActor func testSettingsAndMenuRoundTrip() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["SHOUBIAN_ROUND2_APP"], let base = env["SHOUBIAN_ROUND2_HOME"], let out = env["SHOUBIAN_ROUND2_OUT"] else { throw XCTSkip("运行 script/verify_settings_roundtrip.sh") }
        _ = NSApplication.shared
        let appURL = URL(fileURLWithPath:path).resolvingSymlinksInPath()
        let bundle = try XCTUnwrap(Bundle(url:appURL))
        let version = try XCTUnwrap(bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String)
        let initial = version == "1.0.0"
        let fault = env["SHOUBIAN_MENU_FAULT"] == "1"
        let bundleID = try XCTUnwrap(bundle.bundleIdentifier)
        let isolated = bundleID.hasPrefix("com.shoubian.fixture.settings.")
        try require(isolated || bundleID == "com.tiwei.puar","测试包标识不符")
        let dir = URL(fileURLWithPath:out).appendingPathComponent(version).appendingPathComponent(fault ? "store-retry" : isolated ? "设置副本" : "正式安装")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        try require(AXIsProcessTrusted() && CGPreflightPostEventAccess(), "测试宿主需要既有辅助功能和事件权限")
        try require(NSRunningApplication.runningApplications(withBundleIdentifier:bundleID).isEmpty,"已有 Puar 实例")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false; config.createsNewApplicationInstance = true
        config.environment = ["CFFIXED_USER_HOME":base]
        config.arguments = ["-clipboard.history","NO","-relay.automatic","NO"]
        let run = try await NSWorkspace.shared.openApplication(at:appURL,configuration:config)
        defer { if !run.isTerminated { run.terminate() } }
        try require(run.bundleURL?.resolvingSymlinksInPath() == appURL,"未启动选定的安装副本")
        let app = AXUIElementCreateApplication(run.processIdentifier)
        func windows() -> [AXUIElement] { value(app,kAXWindowsAttribute) as? [AXUIElement] ?? [] }
        func find(_ title:String,_ scope:AXUIElement? = nil,role:String? = nil) -> AXUIElement? {
            // The accessibility tree can change between reads. Capture each match once.
            (scope.map { [$0] } ?? windows()).compactMap { window in self.first(window) { element in
                (role == nil || self.value(element,kAXRoleAttribute) as? String == role) &&
                [kAXTitleAttribute,kAXDescriptionAttribute,kAXValueAttribute].contains { self.value(element,$0) as? String == title }
            } }.first
        }
        func press(_ name:String,_ scope:AXUIElement? = nil,role:String? = kAXButtonRole) async throws {
            try await wait("找不到控件「\(name)」",detail:{
                (scope.map { [$0] } ?? windows()).flatMap { self.tree($0) }
                    .filter { self.value($0,kAXRoleAttribute) as? String == kAXButtonRole }
                    .map(self.labels).filter { !$0.isEmpty }.joined(separator:"|")
            }) { find(name,scope,role:role) != nil }
            let control = try XCTUnwrap(find(name,scope,role:role))
            AXUIElementSetMessagingTimeout(control,1)
            let status = AXUIElementPerformAction(control,kAXPressAction as CFString)
            // A modal alert waits inside AXPress. Its visible result is verified by the next step.
            try require(status == .success || (name == "恢复默认偏好…" && status == .cannotComplete),"按下失败 \(name) \(status.rawValue)")
            try await Task.sleep(for:.milliseconds(130))
        }
        func key(_ code:CGKeyCode, _ flags:CGEventFlags = [], text:String? = nil) throws {
            for down in [true,false] {
                let e = try XCTUnwrap(CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)); e.flags = flags
                if let text, down { let units = Array(text.utf16); e.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units) }; e.postToPid(run.processIdentifier)
            }
        }
        func window(_ title:String) async throws -> AXUIElement {
            try await wait("窗口未出现「\(title)」") { windows().contains { self.value($0,kAXTitleAttribute) as? String == title } }
            return try XCTUnwrap(windows().first { self.value($0,kAXTitleAttribute) as? String == title })
        }
        func close(_ w:AXUIElement) async throws {
            guard let b = value(w,kAXCloseButtonAttribute) else { throw NSError(domain:"窗口缺少关闭按钮",code:1) }
            try require(AXUIElementPerformAction(b as! AXUIElement,kAXPressAction as CFString) == .success,"关闭失败")
            try await wait("窗口仍在") { !windows().contains { CFEqual($0,w) } }
        }
        func menu(_ title:String) async throws {
            let (b,_) = try await menuCommand(title,app:app,releaseURL:appURL)
            try require(AXUIElementPerformAction(b,kAXPressAction as CFString) == .success,"菜单按钮未响应")
        }
        var log = [[String:Any]]()
        func record(_ step:String,_ details:[String:Any] = [:]) throws {
            var row = details; row["step"] = step; row["version"] = version; row["bundleID"] = bundleID; log.append(row)
            try JSONSerialization.data(withJSONObject:log,options:[.prettyPrinted,.sortedKeys]).write(to:dir.appendingPathComponent("actions.json"),options:.atomic)
        }
        func snapshot(_ title:String,_ name:String) async throws {
            guard CGPreflightScreenCaptureAccess() else { return }
            try await Task.sleep(for:.milliseconds(160))
            let share = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
            let own = share.windows.filter { $0.owningApplication?.processID == run.processIdentifier && $0.isOnScreen }
            // Borderless panels can have an AX title while WindowServer omits it.
            func matchingPanel() -> SCWindow? {
                guard let panel = windows().first(where: { self.value($0,kAXTitleAttribute) as? String == title }),
                      let position = value(panel,kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
                      let bounds = value(panel,kAXSizeAttribute), CFGetTypeID(bounds) == AXValueGetTypeID() else { return nil }
                var p = CGPoint.zero, s = CGSize.zero
                guard AXValueGetValue(position as! AXValue,.cgPoint,&p), AXValueGetValue(bounds as! AXValue,.cgSize,&s) else { return nil }
                let matches = own.filter { win in
                    abs(win.frame.minX-p.x) <= 1 && abs(win.frame.minY-p.y) <= 1 &&
                    abs(win.frame.width-s.width) <= 1 && abs(win.frame.height-s.height) <= 1
                }
                return matches.count == 1 ? matches[0] : nil
            }
            let target = try XCTUnwrap(own.first { $0.title == title } ?? matchingPanel(), "找不到本次进程的窗口「" + title + "」")
            let filter = SCContentFilter(desktopIndependentWindow:target)
            let options = SCStreamConfiguration(); options.showsCursor = false; options.includeChildWindows = false; options.ignoreShadowsSingleWindow = true
            options.width = Int(target.frame.width*2); options.height = Int(target.frame.height*2)
            let img = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:options)
            try XCTUnwrap(NSBitmapImageRep(cgImage:img).representation(using:.png,properties:[:])).write(to:dir.appendingPathComponent(name+".png"))
        }
        try await wait("应用启动") { run.isFinishedLaunching }
        if fault {
            let broken = URL(fileURLWithPath:base).appendingPathComponent("Library/Application Support/Shoubian/organizer.sqlite")
            try FileManager.default.createDirectory(at:broken,withIntermediateDirectories:true)
            try await menu("快速记待办")
            var field: AXUIElement?
            try await wait("写入测试未找到输入框") {
                field = windows().compactMap { self.first($0) { self.value($0,kAXRoleAttribute) as? String == kAXTextFieldRole } }.first
                return field != nil
            }
            let input = try XCTUnwrap(field), text = "修好后再保存"
            _ = AXUIElementSetAttributeValue(input,kAXFocusedAttribute as CFString,kCFBooleanTrue)
            _ = AXUIElementSetAttributeValue(input,kAXValueAttribute as CFString,text as CFString)
            try await Task.sleep(for:.milliseconds(150)); try key(36)
            let message = "本机资料暂时无法打开。"
            try await wait("菜单未呈现写入失败消息",detail:{ windows().flatMap { self.tree($0).map(self.labels) }.joined(separator:"|") }) { find(message) != nil }
            try require(value(input,kAXValueAttribute) as? String == text,"失败清空输入")
            try record("保存失败仍显示原输入",["feedback":message,"input":text])
            try FileManager.default.removeItem(at:broken); try key(36)
            try await wait("修复目录后没有保存成功") { find("完成"+text) != nil }; try record("数据库位置是目录 → 回车报错并保留文字 → 恢复有效路径 → 原框回车写入")
            try require(run.terminate(),"异常回归实例未退出"); try await wait("异常回归实例未正常退出") { run.isTerminated }; return
        }
        let note = "青桥验收稿"
        _ = try await menuCommand("设置",app:app,releaseURL:appURL)
        if initial && find("完成"+note) == nil {
            try await press("快速记待办")
            try await wait("快速输入框未就绪") { windows().contains { self.first($0) { self.value($0,kAXRoleAttribute) as? String == kAXTextFieldRole } != nil } }
            let field = try XCTUnwrap(windows().compactMap { self.first($0) { self.value($0,kAXRoleAttribute) as? String == kAXTextFieldRole } }.first)
            let focused = AXUIElementSetAttributeValue(field,kAXFocusedAttribute as CFString,kCFBooleanTrue)
            let set = AXUIElementSetAttributeValue(field,kAXValueAttribute as CFString,note as CFString)
            try record("快速待办输入",["focusStatus":focused.rawValue,"setStatus":set.rawValue,"field":labels(field)])
            try await Task.sleep(for:.milliseconds(200)); try key(36)
        }
        try await wait("菜单中缺少旧版写入的合成待办",detail:{ windows().flatMap { self.tree($0).map(self.labels) }.joined(separator:"|") }) { find("完成"+note) != nil }
        try record("菜单读取 1.0.0 正常保存的合成待办",["fixture":note])
        if !isolated {
            try await press("设置"); let w = try await window("Puar 设置"); try await press("关于",w)
            try require(tree(w).contains { self.labels($0).contains("版本 " + version) },"正式安装版本读取错误")
            try await close(w); try require(run.terminate(),"无法退出"); try await wait("未正常退出") { run.isTerminated }; try record("正式安装包核对版本、关闭并退出"); return
        }
        if !initial {
            let secondTabLabel = find("局域网快传") != nil ? "局域网快传" : (find("待办清单") != nil ? "待办清单" : nil)
            try await press(secondTabLabel ?? "展开或收起命令"); try require(find("屏幕贴图") == nil,"切换后仍见命令")
            try await press("搜索命令")
            let edit = try XCTUnwrap(windows().compactMap { self.first($0) { self.value($0,kAXRoleAttribute) as? String == kAXTextFieldRole } }.first)
            _ = AXUIElementSetAttributeValue(edit,kAXFocusedAttribute as CFString,kCFBooleanTrue)
            _ = AXUIElementSetAttributeValue(edit,kAXValueAttribute as CFString,"无此项目" as CFString)
            try await wait("未呈现无结果") { find("没有匹配的命令") != nil }; try await press("清除搜索")
            _ = AXUIElementSetAttributeValue(edit,kAXValueAttribute as CFString,"贴图" as CFString)
            try await wait("筛选结果错误") { find("屏幕贴图") != nil && find("网络代理") == nil }
            try key(53); try await wait("搜索未退出") { find("工具箱") != nil || find("快速记待办") != nil }; try await press(secondTabLabel != nil ? "工具箱" : "展开或收起命令")
            try record("切换分栏 → 搜索无结果 → 清除 → 筛出贴图 → Esc → 返回工具箱")
        }
        try await press("设置")
        var settings = try await window("Puar 设置")
        var size = CGSize(width:610,height:390)
        let axSize = try XCTUnwrap(AXValueCreate(.cgSize,&size)); try require(AXUIElementSetAttributeValue(settings,kAXSizeAttribute as CFString,axSize) == .success,"无法调节设置窗口")
        for theme in ["浅色","深色"] {
            try await press("通用",settings); try await press(theme,settings,role:nil)
            for page in ["通用","快捷键","模块","权限","剪贴板",find("翻译",settings) != nil ? "翻译" : "翻译语言","数据","关于"] {
                try await press(page,settings)
                try await snapshot("Puar 设置",theme+"-"+page)
                let controls = tree(settings).filter { self.value($0,kAXRoleAttribute) as? String == kAXButtonRole }.map(labels).filter { !$0.isEmpty }
                if !initial && page == "权限" {
                    for permission in ["屏幕与系统声音", "麦克风", "辅助功能"] {
                        try require(controls.contains("打开" + permission + "的系统设置"), "权限入口名称不明确")
                    }
                }
                try record("设置 → "+page,["appearance":theme,"buttons":controls])
            }
        }
        if !initial {
            _ = run.activate(options: [.activateAllWindows])
            AXUIElementPerformAction(settings, kAXRaiseAction as CFString)
            try await wait("设置窗口未获得键盘焦点") { run.isActive }
            try await press("快捷键",settings); try await press("笔记，设置组合键",settings)
            try await wait("快捷键录入框没有出现") { find("录入组合键", settings) != nil }
            try key(9,[.maskControl,.maskAlternate]); try await wait("没有快捷键冲突反馈", detail: {
                self.tree(settings).map(self.labels).filter { !$0.isEmpty }.joined(separator: "|")
            }) { self.tree(settings).contains { self.labels($0).contains("其他命令使用") } }
            try key(53); try record("为笔记录入 ⌃⌥V，冲突后取消")
            try await press("模块",settings); try await press("网络代理",settings,role:kAXCheckBoxRole)
            try await close(settings); _ = try await menuCommand("设置",app:app,releaseURL:appURL)
            try require(find("网络代理") == nil,"模块关闭后菜单仍显示网络代理"); try await press("设置"); settings = try await window("Puar 设置")
            try record("禁用网络代理 → 关闭设置 → 重新打开菜单，命令已移除")
            try await press("剪贴板",settings)
            let label = try XCTUnwrap(find("保存剪贴板历史",settings))
            func frame(_ element:AXUIElement) -> CGRect? {
                guard let origin = value(element,kAXPositionAttribute), let dim = value(element,kAXSizeAttribute),
                      CFGetTypeID(origin) == AXValueGetTypeID(), CFGetTypeID(dim) == AXValueGetTypeID() else { return nil }
                var p = CGPoint.zero, s = CGSize.zero
                guard AXValueGetValue(origin as! AXValue,.cgPoint,&p), AXValueGetValue(dim as! AXValue,.cgSize,&s) else { return nil }
                return CGRect(origin:p,size:s)
            }
            let labelFrame = try XCTUnwrap(frame(label))
            let rowControls = tree(settings).filter { element in
                guard let r = frame(element), r.minX > labelFrame.minX, abs(r.midY - labelFrame.midY) < 8 else { return false }
                return !CFEqual(label,element) && r.width > 8 && r.width < 95
            }
            try record("找到剪贴板历史开关",["sameRowControls":rowControls.map { (self.value($0,kAXRoleAttribute) as? String ?? "") + " " + self.labels($0) }])
            let toggle = try XCTUnwrap(rowControls.first { [kAXCheckBoxRole,"AXSwitch",kAXButtonRole].contains(self.value($0,kAXRoleAttribute) as? String ?? "") })
            try require(AXUIElementPerformAction(toggle,kAXPressAction as CFString) == .success,"历史开关没有响应")
            try await press("取消"); try record("在设置内启用历史 → 取消确认")
        }
        if find("翻译",settings) != nil {
            try await press("翻译",settings)
            try require(find("服务地址",settings) != nil && find("API Key",settings) != nil, "缺少翻译服务设置")
            try record("配置翻译服务")
        } else {
            try await press("翻译语言",settings); try await press("管理翻译语言…",settings)
            let languages = try await window("翻译语言包")
            try await snapshot("翻译语言包","语言包"); try await close(languages)
        }
        try await press("数据", settings)
        let hasWorkspace = tree(settings).contains { self.value($0, kAXIdentifierAttribute) as? String == "settings.nav.data" }
        try await press("管理历史与片段…", settings)
        let opened = hasWorkspace ? "剪贴板" : initial ? "剪贴板设置" : "快捷剪贴板"
        let target = try await window(opened)
        if hasWorkspace {
            try await wait("工作台未显示剪贴板历史与片段") {
                find("历史记录", target) != nil && find("常用片段", target) != nil
            }
        }
        try await snapshot(opened, "管理历史与片段")
        try record("数据 → 管理历史与片段", ["observedWindow": opened])
        if initial || hasWorkspace { try await close(target) }
        else {
            try key(53)
            try await wait("快捷剪贴板未关闭") { !windows().contains { CFEqual($0, target) } }
        }
        try await press("恢复默认偏好…",settings); try await press("取消")
        try await press("恢复默认偏好…",settings); try await press("恢复默认")
        try await wait("重置缺少反馈") { self.tree(settings).contains { self.labels($0).contains("已恢复默认") || self.labels($0).contains("保留原设置") } }
        try record("恢复默认 → 取消 → 重试 → 确认")
        try key(13,.maskCommand); try await Task.sleep(for:.milliseconds(280)); let closed = !windows().contains { CFEqual($0,settings) }
        try record("设置窗口 ⌘W",["closed":closed]); if !initial { try require(closed,"⌘W 未关闭设置") }
        if !closed { try await close(settings) }
        _ = try await menuCommand("设置",app:app,releaseURL:appURL)
        try await wait("重置后待办消失") { find("完成"+note) != nil }; try record("重置后重新打开菜单仍有同一条待办")
        try await press("设置"); settings = try await window("Puar 设置"); try await press("关于",settings)
        try require(tree(settings).contains { self.labels($0).contains("版本 " + version) },"关于版本错误"); try await close(settings)
        try await menu("屏幕贴图"); let pins = try await window("贴图"); try await snapshot("贴图","空贴图"); try record("菜单 → 屏幕贴图",["state":tree(pins).map(labels).joined(separator:" ")]); try await close(pins)
        try require(run.terminate(),"未接收退出"); try await wait("未正常退出") { run.isTerminated }; try record("再次打开设置、核对版本并正常退出")
    }

    private func output(_ program: String,_ args: [String]) throws -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath:program); p.arguments = args
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        try p.run()
        let result = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        try require(p.terminationStatus == 0,URL(fileURLWithPath:program).lastPathComponent + " 失败")
        return String(decoding:result,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    private func number(_ program: String,_ args: [String]) throws -> Int {
        let value = try output(program,args)
        return try XCTUnwrap(Int(value),"本机夹具未返回唯一数值")
    }
    private static let loopbackClient = #"""
    import http.client, http.server, sys, threading, time
    marker = b"shoubian-loopback-origin"
    payload = marker + b"." * 131072
    class Origin(http.server.BaseHTTPRequestHandler):
        def log_message(self,*args): pass
        def do_GET(self):
            self.send_response(200)
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload[:65536])
            self.wfile.flush()
            time.sleep(2.5)
            self.wfile.write(payload[65536:])
    with http.server.HTTPServer(("127.0.0.1",0), Origin) as server:
        threading.Thread(target=server.handle_request,daemon=True).start()
        client = http.client.HTTPConnection("127.0.0.1",int(sys.argv[1]),timeout=6)
        client.request("GET","http://127.0.0.1:%d/fixture" % server.server_port)
        assert client.getresponse().read() == payload
        print(marker.decode("ascii"))
        client.close()
    """#

    @MainActor func menuCommand(_ title: String, app: AXUIElement, releaseURL: URL,
                                        pollMilliseconds: Int = 60) async throws -> (AXUIElement, String) {
        func windows() -> [AXUIElement] { value(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
        var entry = "AXPress 状态栏 Puar"
        var invoked = false
        if let extraValue = value(app,kAXExtrasMenuBarAttribute), CFGetTypeID(extraValue) == AXUIElementGetTypeID() {
            let bar = extraValue as! AXUIElement
            if let item = first(bar, matching: { self.labels($0).contains("Puar") && self.value($0,kAXRoleAttribute) as? String != kAXMenuBarRole }) {
                invoked = AXUIElementPerformAction(item,kAXPressAction as CFString) == .success
            }
        }
        if !invoked, let bar = value(app, kAXMenuBarAttribute),
           CFGetTypeID(bar) == AXUIElementGetTypeID(),
           let shortcut = first(bar as! AXUIElement, matching: {
               self.value($0, kAXRoleAttribute) as? String == kAXMenuItemRole && self.labels($0).contains("打开快捷面板")
           }) {
            invoked = AXUIElementPerformAction(shortcut, kAXPressAction as CFString) == .success
            if invoked { entry = "AXPress 应用菜单中的打开快捷面板" }
        }
        if !invoked {
            // Older upgrade fixtures only expose their panel through status or reopen.
            entry = "Launch Services 重开菜单"
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            _ = try await NSWorkspace.shared.openApplication(at: releaseURL, configuration: config)
        }
        var command: AXUIElement?
        try await wait("菜单中找不到" + title, pollMilliseconds: pollMilliseconds) {
            for window in windows() {
                let isButton: (AXUIElement) -> Bool = { self.value($0, kAXRoleAttribute) as? String == kAXButtonRole }
                let buttons = self.tree(window).filter(isButton)
                let panel = self.labels(window).contains("Puar 快捷面板")
                // Older versions have an untitled panel, distinguished by its Quit button.
                guard panel || buttons.contains(where: { self.value($0, kAXTitleAttribute) as? String == "退出" || self.value($0, kAXDescriptionAttribute) as? String == "退出" }) else { continue }
                command = buttons.first { element in
                    let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { self.value(element, $0) as? String }
                    return names.contains(title) || (!panel && names.contains(where: { $0.contains(title) }))
                }
                if command != nil { break }
            }
            return command != nil
        }
        return (try XCTUnwrap(command),entry)
    }

    func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success ? result : nil
    }
    func labels(_ element: AXUIElement) -> String {
        [kAXTitleAttribute,kAXDescriptionAttribute,kAXValueAttribute].compactMap { value(element,$0) as? String }.joined(separator:" ")
    }
    func tree(_ root: AXUIElement) -> [AXUIElement] {
        var seen = [root], i = 0
        while i < seen.count && seen.count < 350 {
            let node = seen[i]
            var children = value(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
            if i == 0 {
                for sheet in value(node,"AXSheets") as? [AXUIElement] ?? [] where !children.contains(where:{ CFEqual($0,sheet) }) {
                    children.append(sheet)
                }
            }
            seen.append(contentsOf:children); i += 1
        }
        return seen
    }
    func first(_ root: AXUIElement, matching: (AXUIElement) -> Bool) -> AXUIElement? {
        tree(root).first(where: matching)
    }
    func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw NSError(domain: "SignedMenuHost", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    @MainActor func captureWindow(pid: pid_t, title: String, at destination: URL) async throws {
        try require(CGPreflightScreenCaptureAccess(), "宿主缺少单窗口截图权限")
        try await Task.sleep(for: .milliseconds(180))
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let own = try XCTUnwrap(content.windows.first { $0.owningApplication?.processID == pid && $0.title == title })
        let filter = SCContentFilter(desktopIndependentWindow: own)
        let sc = SCStreamConfiguration()
        sc.showsCursor = false
        sc.ignoreShadowsSingleWindow = true
        sc.width = Int(own.frame.width * CGFloat(filter.pointPixelScale))
        sc.height = Int(own.frame.height * CGFloat(filter.pointPixelScale))
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: sc)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: destination)
    }
    @nonobjc @MainActor final func wait(_ message: String, pollMilliseconds: Int = 60, detail: () -> String = { "" },
                                 until: () -> Bool) async throws {
        let end = Date().addingTimeInterval(5)
        while Date() < end {
            if until() { return }
            try await Task.sleep(for: .milliseconds(pollMilliseconds))
        }
        try require(false, message + " " + detail())
    }
}

extension SignedMenuHostTests {
    /// Operate only on the staged app and temporary data. Captures are filtered to one owned window.
    @MainActor func testSignedRecordingRecoveryAndEmptyQueue() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["SHOUBIAN_RP_APP"], let report = env["SHOUBIAN_RP_EVIDENCE"],
              let media = env["SHOUBIAN_RP_SEED_MOV"] else { throw XCTSkip("需要隔离安装包及合成视频。") }
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let bundle = try XCTUnwrap(Bundle(url: url))
        let version = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let baseline = version == "1.0.0"
        try require(bundle.bundleIdentifier == "com.tiwei.puar" && AXIsProcessTrusted(), "需要正式包和已有 AX 授权")
        try require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.tiwei.puar").isEmpty, "已有 Puar 实例")
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("rp-home-" + UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let folder = home.appendingPathComponent("Library/Application Support/Shoubian/Recordings")
        let id = UUID().uuidString, draft = folder.appendingPathComponent(id)
        try fm.createDirectory(at: draft, withIntermediateDirectories: true)
        let session: [String: Any] = ["id":id, "created":Date().timeIntervalSinceReferenceDate, "mode":"窗口", "systemSound":false, "microphone":false]
        try JSONSerialization.data(withJSONObject: session).write(to: draft.appendingPathComponent("session.json"))
        let recordingFile = draft.appendingPathComponent("video-0000000000000000.mov")
        try fm.copyItem(at: URL(fileURLWithPath: media), to: recordingFile)
        func digest(_ file: URL) throws -> String {
            try SHA256.hash(data: Data(contentsOf: file)).map { String(format:"%02x",$0) }.joined()
        }
        let originalMediaHash = try digest(recordingFile)
        let destination = URL(fileURLWithPath: report)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false; config.createsNewApplicationInstance = true
        config.environment = ["CFFIXED_USER_HOME":home.path]
        // The app persists its appearance on launch. Use the current preference for signed-bundle tests.
        config.arguments = ["-clipboard.history","NO","-relay.automatic","NO","-relay.access","仅本地端口"]
        let run = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        try require(run.bundleURL?.resolvingSymlinksInPath() == url, "启动了其他应用")
        defer { run.terminate() }
        let app = AXUIElementCreateApplication(run.processIdentifier)
        var actions = [String]()
        func withLabel(_ label: String, in root: AXUIElement) -> AXUIElement? {
            first(root) { element in
                [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].contains { key in
                    self.value(element, key) as? String == label
                }
            }
        }
        func window(_ title: String) async throws -> AXUIElement {
            var match: AXUIElement?
            try await wait(title + " 窗口未出现") {
                match = (self.value(app, kAXWindowsAttribute) as? [AXUIElement])?.first {
                    self.value($0, kAXTitleAttribute) as? String == title
                }
                return match != nil
            }
            return try XCTUnwrap(match)
        }
        func element(_ label: String, in w: AXUIElement) async throws -> AXUIElement {
            var match: AXUIElement?
            try await wait(label + " 控件未出现", detail: { self.tree(w).map(self.labels).joined(separator: "|") }) {
                match = withLabel(label, in: w)
                return match != nil
            }
            return try XCTUnwrap(match)
        }
        func press(_ label: String, in w: AXUIElement) async throws {
            let target = try await element(label, in: w)
            try require(AXUIElementPerformAction(target, kAXPressAction as CFString) == .success, label + " 无法按下")
            actions.append(label)
        }
        func open(_ title: String) async throws -> AXUIElement {
            let (command, entry) = try await menuCommand(title, app: app, releaseURL: url)
            try require(AXUIElementPerformAction(command, kAXPressAction as CFString) == .success, title + " 菜单无法激活")
            actions.append(entry + " → " + title)
            return try await window(title)
        }
        func screenshot(_ title: String, _ name: String) async throws {
            try await captureWindow(pid: run.processIdentifier, title: title, at: destination.appendingPathComponent(name + ".png"))
        }
        try await Task.sleep(for: .milliseconds(500))
        let rec = try await open("录屏与录音")
        _ = try await element("未保存的录屏", in: rec)
        try await screenshot("录屏与录音", "recovered")
        try await press("选择保存位置…", in: rec)
        var sheet: AXUIElement?
        try await wait("录制保存面板未出现") {
            sheet = self.first(rec) { self.value($0, kAXRoleAttribute) as? String == kAXSheetRole }
            return sheet != nil
        }
        let attached = try XCTUnwrap(sheet)
        var cancel: AXUIElement?
        try await wait("系统保存面板没有取消按钮", detail: { self.tree(attached).compactMap { self.value($0,kAXRoleAttribute) as? String }.joined(separator:" ") }) {
            if let entry = self.value(attached,kAXCancelButtonAttribute), CFGetTypeID(entry) == AXUIElementGetTypeID() {
                cancel = (entry as! AXUIElement)
            } else { cancel = withLabel("取消", in: attached) ?? withLabel("Cancel", in: attached) }
            return cancel != nil
        }
        try require(AXUIElementPerformAction(try XCTUnwrap(cancel),kAXPressAction as CFString) == .success, "保存面板取消按钮无法按下")
        try await wait("取消后保存面板仍在") { self.first(rec) { self.value($0, kAXRoleAttribute) as? String == kAXSheetRole } == nil }
        let cancelledMediaHash = try digest(recordingFile)
        try require(originalMediaHash == cancelledMediaHash, "取消保存后原草稿内容改变")
        actions.append("保存面板点取消 → 原草稿仍在")
        try await press("稍后处理", in: rec)
        try await press("仅录音", in: rec)
        let deferredMediaHash = try digest(recordingFile)
        try require(originalMediaHash == deferredMediaHash, "稍后处理后原草稿内容改变")
        _ = try await element("开始录音", in: rec)
        func soundSwitches() -> [AXUIElement] {
            tree(rec).filter { element in
                let role = self.value(element,kAXRoleAttribute) as? String
                return role == kAXCheckBoxRole || role == "AXSwitch"
            }
        }
        func switchOn(_ control: AXUIElement) -> Bool? {
            if let n = value(control,kAXValueAttribute) as? NSNumber { return n.boolValue }
            if let v = value(control,kAXValueAttribute) as? String { return v == "1" }
            return nil
        }
        let toggles = soundSwitches()
        try require(toggles.count == 2, "未找到两个音源开关 " + tree(rec).map { (value($0,kAXRoleAttribute) as? String ?? "") + "/" + labels($0) }.joined(separator:"|"))
        for control in toggles where switchOn(control) == true {
            try require(AXUIElementPerformAction(control,kAXPressAction as CFString) == .success, "音源开关不能关闭")
        }
        try await wait("音源仍有一个开启，停止操作") {
            let controls = soundSwitches()
            return controls.count == 2 && controls.allSatisfy { switchOn($0) == false }
        }
        actions.append("通过实际开关关闭所有音源")
        let startAudio = try await element("开始录音", in: rec)
        let startEnabled = value(startAudio, kAXEnabledAttribute) as? Bool ?? false
        if baseline { try await press("开始录音", in: rec) }
        else { XCTAssertFalse(startEnabled) }
        _ = try await element("请至少选择一个音源。", in: rec)
        try await screenshot("录屏与录音", "empty-audio")
        try await press("取消", in: rec)
        let proxy = try await open("网络代理")
        try await press("节点队列", in: proxy)
        let up = try await element("上移", in: proxy)
        let enabled = value(up, kAXEnabledAttribute) as? Bool ?? false
        try await screenshot("网络代理", "empty-queue")
        if !baseline {
            XCTAssertFalse(enabled)
            try await press("导入订阅或配置…", in: proxy)
        } else { try await press("订阅", in: proxy) }
        _ = try await element("从文件导入…", in: proxy)
        let checked: [String:Any] = ["version":version, "entryActions":actions, "recoveredMediaAfterSaveSheetCancel":true,
            "startWithNoAudioSourceEnabled":startEnabled, "emptyQueueMoveUpEnabled":enabled,
            "requiredLabels":["系统声音","麦克风","选择保存位置…","稍后处理","开始录音","上移","下移","保存","从文件导入…"]]
        try JSONSerialization.data(withJSONObject: checked, options: [.prettyPrinted,.sortedKeys]).write(to:
            destination.appendingPathComponent("window-actions.json"))
        if !baseline {
            let file = home.appendingPathComponent("受控订阅.json")
            let rows: [[String:Any]] = ["海岸主线","西部备用"].enumerated().map {
                ["name":$0.element, "server":"127.0.0.1", "type":"http", "port":19001 + $0.offset]
            }
            try JSONSerialization.data(withJSONObject: ["proxies":rows]).write(to: file)
            let importButton = try await element("从文件导入…", in: proxy)
            Task.detached { AXUIElementPerformAction(importButton, kAXPressAction as CFString) }
            try await wait("未弹出本机文件选择器") {
                let candidates = self.value(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
                return candidates.contains { self.value($0,kAXTitleAttribute) as? String == "选择节点配置或订阅文件" }
            }
            func verifyPanelTarget() throws {
                let front = NSWorkspace.shared.frontmostApplication
                let panelService = front?.bundleIdentifier == "com.apple.appkit.xpc.openAndSavePanelService"
                try require(front?.processIdentifier == run.processIdentifier || panelService, "文件面板没有前台焦点")
                let windows = self.value(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
                try require(windows.contains { self.value($0,kAXTitleAttribute) as? String == "选择节点配置或订阅文件" },
                            "隔离应用已关闭文件选择器")
            }
            func send(_ code: CGKeyCode, flags: CGEventFlags = [], text: String? = nil) throws {
                try verifyPanelTarget()
                for down in [true,false] {
                    let event = try XCTUnwrap(CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down))
                    event.flags = flags
                    if down, let text {
                        let units = Array(text.utf16)
                        event.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)
                    }
                    event.post(tap: .cghidEventTap)
                }
            }
            try send(5, flags: [.maskCommand,.maskShift])
            let system = AXUIElementCreateSystemWide()
            var field: AXUIElement?
            try await wait("前往文件面板未聚焦路径输入框") {
                guard let node = self.value(system,kAXFocusedUIElementAttribute), CFGetTypeID(node) == AXUIElementGetTypeID() else { return false }
                let el = node as! AXUIElement
                let role = self.value(el,kAXRoleAttribute) as? String
                guard role == kAXTextFieldRole || role == kAXComboBoxRole else { return false }
                field = el
                return true
            }
            try verifyPanelTarget()
            try send(0, flags:[.maskCommand])
            try send(0, text: file.path)
            try await wait("前往文件未读回合成路径") {
                field.map { self.value($0,kAXValueAttribute) as? String == file.path } == true
            }
            try send(36)
            try await Task.sleep(for: .milliseconds(450))
            let panels = self.value(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
            if let chooser = panels.first(where: { self.value($0,kAXTitleAttribute) as? String == "选择节点配置或订阅文件" }) {
                if let button = withLabel("打开", in: chooser) ?? withLabel("Open", in: chooser) {
                    try require(self.value(button,kAXEnabledAttribute) as? Bool == true, "尚未选中受控文件")
                    try require(AXUIElementPerformAction(button,kAXPressAction as CFString) == .success, "文件面板无法确认")
                } else { try send(36) }
            }
            _ = try await element("海岸主线", in: proxy)
            _ = try await element("西部备用", in: proxy)
            actions.append("系统文件选择器 → 受控订阅 → 两个节点")
            try await screenshot("网络代理", "subscription-preview")
            try await press("取消", in: proxy)
            try await wait("取消后仍显示预览") { withLabel("确认导入", in: proxy) == nil }
            XCTAssertFalse(fm.fileExists(atPath: home.appendingPathComponent("Library/Application Support/Shoubian/Proxy/library.sealed").path))
        }
        try await press("日志", in: proxy)
        _ = try await element("暂无连接日志", in: proxy)
        let record: [String: Any] = ["version":version, "actions":actions, "emptyQueueMoveUpEnabled":enabled, "startWithNoAudioSourceEnabled":startEnabled,
            "recoveredMediaAfterSaveSheetCancel":true, "collectedAt":ISO8601DateFormatter().string(from: Date()),
            "mediaSHA256BeforeCancel":originalMediaHash,"mediaSHA256AfterCancel":cancelledMediaHash,"mediaSHA256AfterLater":deferredMediaHash,
            "executableSHA256": try SHA256.hash(data: Data(contentsOf: XCTUnwrap(bundle.executableURL))).map { String(format:"%02x",$0) }.joined()]
        try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted,.sortedKeys]).write(to: destination.appendingPathComponent("actions.json"))
    }
}

extension SignedMenuHostTests {
    @MainActor func testIsolatedNativeSubscriptionConfirmationAndQueueEditing() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let appPath = env["SHOUBIAN_RP_FIXTURE"], let reportPath = env["SHOUBIAN_RP_EVIDENCE"] else { throw XCTSkip("需要临时库原生代理界面宿主。") }
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: appPath).resolvingSymlinksInPath()
        try require(Bundle(url: url)?.bundleIdentifier == "com.shoubian.fixture.relay-preview" && AXIsProcessTrusted(), "宿主或 AX 权限不符")
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("relay-ui-" + UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: home) }
        let names = ["海岸首选节点", "西部办公备用线路与跨时区排班测试", "第三顺位"]
        let file = home.appendingPathComponent("本机受控配置.json"), store = home.appendingPathComponent("store.json")
        let rows: [[String:Any]] = names.enumerated().map { ["name": $0.element, "server":"127.0.0.1", "type":"http", "port":19001 + $0.offset] }
        try JSONSerialization.data(withJSONObject: ["proxies":rows]).write(to: file)
        let config = NSWorkspace.OpenConfiguration()
        config.environment = ["CFFIXED_USER_HOME":home.path]
        config.arguments = [file.path, store.path]
        config.createsNewApplicationInstance = true
        let run = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        defer { run.terminate() }
        let ax = AXUIElementCreateApplication(run.processIdentifier)
        try await wait("测试代理窗口未就绪") { (self.value(ax,kAXWindowsAttribute) as? [AXUIElement])?.isEmpty == false }
        let window = try XCTUnwrap((value(ax,kAXWindowsAttribute) as? [AXUIElement])?.first)
        var minimum = CGSize(width: 600, height: 380)
        let bounds = try XCTUnwrap(AXValueCreate(.cgSize, &minimum))
        try require(AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,bounds) == .success, "无法在临时宿主设定最小尺寸")
        func find(_ name: String) -> AXUIElement? {
            for w in value(ax, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                if let element = first(w, matching: { el in
                    [kAXDescriptionAttribute,kAXValueAttribute,kAXTitleAttribute].contains { self.value(el,$0) as? String == name }
                }) { return element }
            }
            return nil
        }
        func click(_ name: String) async throws {
            try await wait("未显示" + name) { find(name) != nil }
            try require(AXUIElementPerformAction(try XCTUnwrap(find(name)), kAXPressAction as CFString) == .success, name + "未响应")
            try await Task.sleep(for: .milliseconds(130))
        }
        func storedOrder() -> [String]? {
            guard let data = try? Data(contentsOf: store), let object = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
                  let sources = object["sources"] as? [[String:Any]], let nodes = sources.first?["nodes"] as? [[String:Any]],
                  let order = object["queue"] as? [String] else { return nil }
            return order.compactMap { id in nodes.first { $0["id"] as? String == id }?["name"] as? String }
        }
        func picture(_ name: String) async throws {
            let list = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let w = try XCTUnwrap(list.windows.first { $0.owningApplication?.processID == run.processIdentifier && $0.title == "网络代理" })
            let filter = SCContentFilter(desktopIndependentWindow: w)
            let sc = SCStreamConfiguration()
            sc.width = Int(w.frame.width * CGFloat(filter.pointPixelScale)); sc.height = Int(w.frame.height * CGFloat(filter.pointPixelScale))
            sc.showsCursor = false; sc.ignoreShadowsSingleWindow = true
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: sc)
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: reportPath).appendingPathComponent(name + ".png"))
        }
        try fm.createDirectory(atPath: reportPath, withIntermediateDirectories: true)
        try await wait("原生预览未列出三个节点") { names.allSatisfy { find($0) != nil } }
        XCTAssertFalse(fm.fileExists(atPath: store.path))
        try await picture("subscription-preview")
        try await click("确认导入")
        try await wait("确认后未持久化三个节点") { storedOrder() == names }
        let imported: [String:Any] = ["version":"1.0.1", "driver":"AX 确认导入", "store":"临时 JSON",
            "nodeNames":try XCTUnwrap(storedOrder()), "previewDidNotWrite":true]
        try JSONSerialization.data(withJSONObject: imported, options: [.prettyPrinted,.sortedKeys]).write(to:
            URL(fileURLWithPath: reportPath).appendingPathComponent("subscription-confirmed.json"))
        try await click("节点队列")
        try await wait("未显示第二项") { find(names[1]) != nil }
        let rowText = try XCTUnwrap(find(names[1]))
        var position = CGPoint.zero, size = CGSize.zero
        let p = try XCTUnwrap(value(rowText, kAXPositionAttribute)), s = try XCTUnwrap(value(rowText, kAXSizeAttribute))
        try require(AXValueGetValue(p as! AXValue, .cgPoint, &position) && AXValueGetValue(s as! AXValue, .cgSize, &size), "无法定位所选节点")
        let point = CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2)
        var hit: AXUIElement?
        try require(AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
                    "无法核实被点击的控件")
        var hitPID: pid_t = 0
        AXUIElementGetPid(try XCTUnwrap(hit), &hitPID)
        try require(hitPID == run.processIdentifier, "选中行被其他窗口遮挡")
        for kind in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point, mouseButton: .left))
            event.setIntegerValueField(.mouseEventClickState, value:1)
            event.post(tap: .cghidEventTap)
        }
        try await wait("选中行后未允许上移") { find("上移").map { self.value($0,kAXEnabledAttribute) as? Bool == true } == true }
        try await click("上移")
        try await click("保存")
        let changed = [names[1], names[0], names[2]]
        try await wait("节点顺序未按点击操作保存") { storedOrder() == changed }
        try await picture("subscription-reordered")
        let result: [String:Any] = ["version":"1.0.1", "driver":"独立 AX XCTest 操作原生代理窗口；临时 JSON 存储",
            "before":names, "after":changed, "previewDidNotWrite":true, "actions":["确认导入","节点队列","点击第二行","上移","保存"],
            "usedSystemKeychain":false, "usedSystemProxy":false]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted,.sortedKeys]).write(to: URL(fileURLWithPath: reportPath).appendingPathComponent("subscription-actions.json"))
    }
}
