import AppKit
import Carbon
import Combine
import FinderMenuKit
import QuartzCore
import SwiftUI
import XCTest
@testable import Shoubian

final class DesignShowcaseSnapshotTests: XCTestCase {
    private static let outputKey = "SHOUBIAN_DESIGN_AUDIT_DIR"
    private static let rendererKey = "SHOUBIAN_DESIGN_RENDER_ROOT"
    private static let compactKey = "SHOUBIAN_DESIGN_COMPACT"
    private static let compact = ProcessInfo.processInfo.environment[compactKey] == "1"
    private static let workspaceSize = compact ? CGSize(width: 760, height: 500) : CGSize(width: 980, height: 660)
    private static let settingsSize = compact ? CGSize(width: 610, height: 390) : CGSize(width: 840, height: 620)
    private static let proxyTabs = [("connect", "连接"), ("queue", "节点队列"), ("rules", "规则"), ("logs", "日志")]
    private static let organizerTabs = [("todos", "待办"), ("history", "完成历史")]
    private static let settings = [
        ("general", "通用"), ("statusbar", "状态栏"), ("shortcuts", "快捷键"), ("modules", "模块"),
        ("permissions", "权限"), ("clipboard", "剪贴板"), ("translation", "翻译"),
        ("routing", "智能路由"), ("ai", "AI 服务"), ("finder", "右键助手"),
        ("windows", "窗口管理"), ("data", "数据"), ("about", "关于")
    ]

    private enum Theme: String, CaseIterable {
        case light, dark
        var appearance: NSAppearance.Name { self == .light ? .aqua : .darkAqua }
        var scheme: ColorScheme { self == .light ? .light : .dark }
    }

    private struct AuditFailure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    @MainActor
    func testExportDesignShowcase() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment[Self.outputKey], !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw XCTSkip("未设置 SHOUBIAN_DESIGN_AUDIT_DIR，跳过设计审计截图")
        }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        if let path = environment[Self.rendererKey] {
            try await renderIsolatedShowcase(root: URL(fileURLWithPath: path, isDirectory: true), to: output)
            return
        }

        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("ShoubianDesignAudit-" + UUID().uuidString, isDirectory: true)
        let home = root.appendingPathComponent("home", isDirectory: true)
        let staging = root.appendingPathComponent("png", isDirectory: true)
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: staging, withIntermediateDirectories: true)

        // 部分正式页面会直接打开应用支持目录。让系统在子进程启动前就选用全新的用户目录。
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        child.arguments = ["xctest", "-XCTest", "\(NSStringFromClass(Self.self))/testExportDesignShowcase",
                           Bundle(for: Self.self).bundlePath]
        let inheritedKeys = ["PATH", "TMPDIR", "DEVELOPER_DIR", "DYLD_FRAMEWORK_PATH", "DYLD_LIBRARY_PATH"]
        var settings = environment.filter { inheritedKeys.contains($0.key) }
        settings["CFFIXED_USER_HOME"] = home.path
        settings[Self.rendererKey] = root.path
        settings[Self.outputKey] = staging.path
        settings[Self.compactKey] = Self.compact ? "1" : "0"
        child.environment = settings
        try await Task.detached {
            try child.run()
            child.waitUntilExit()
            guard child.terminationReason == .exit, child.terminationStatus == 0 else {
                throw AuditFailure("设计审计渲染进程异常退出（\(child.terminationStatus)）。")
            }
        }.value

        let pages = WorkspacePage.allCases.map { "workspace-\($0)" }
            + Self.proxyTabs.map { "workspace-proxy-" + $0.0 }
            + Self.organizerTabs.map { "workspace-organizer-" + $0.0 }
            + ["workspace-command-palette", "menu-tools", "menu-tasks", "menu-proxy", "settings-custom-accent"]
            + ["workspace-snippets", "onboarding-permissions", "onboarding-ready", "menu-search"]
            + ["workspace-transfer-queue", "workspace-clipboard-empty", "settings-shortcut-search", "settings-service-editor"]
            + Self.settings.map { "settings-" + $0.0 }
        let expected = Set(Theme.allCases.flatMap { theme in pages.map { "\($0)-\(theme.rawValue).png" } })
        XCTAssertEqual(Set(Self.settings.map(\.1)), Set(PreferencePage.allCases.map(\.rawValue)), "所有设置页面都需要明暗色快照")
        XCTAssertEqual(expected.count, pages.count * Theme.allCases.count, "截图命名不能重复")
        let actual = try Set(files.contentsOfDirectory(atPath: staging.path))
        guard expected == actual else {
            throw AuditFailure("截图清单有差异：\(expected.symmetricDifference(actual).sorted().joined(separator: "、"))")
        }
        try files.createDirectory(at: output, withIntermediateDirectories: true)
        for name in expected.sorted() {
            try Data(contentsOf: staging.appendingPathComponent(name)).write(to: output.appendingPathComponent(name), options: .atomic)
        }
    }

    @MainActor
    private func renderIsolatedShowcase(root: URL, to output: URL) async throws {
        let files = FileManager.default
        let home = root.appendingPathComponent("home", isDirectory: true)
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        func path(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
        guard path(root.deletingLastPathComponent()) == path(files.temporaryDirectory),
              root.lastPathComponent.hasPrefix("ShoubianDesignAudit-"),
              path(files.homeDirectoryForCurrentUser) == path(home),
              path(support) == path(home.appendingPathComponent("Library/Application Support")),
              path(output) == path(root.appendingPathComponent("png")) else {
            throw AuditFailure("临时用户目录或应用支持目录未隔离。")
        }

        _ = NSApplication.shared
        let icon = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/AppIcon.icns")
        NSApp.applicationIconImage = try XCTUnwrap(NSImage(contentsOf: icon))
        let suite = "Shoubian.DesignAudit." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: ClipPref.history)
        defaults.set(true, forKey: ClipPref.paused)
        defaults.set("https://translation.example.invalid/v1", forKey: "translation.baseURL")
        for (action, code, label) in [(ToolAction.recording, kVK_ANSI_R, "R"), (.notes, kVK_ANSI_N, "N")] {
            let chord = KeyChord(code: UInt32(code), modifiers: UInt32(controlKey | cmdKey), label: label)
            defaults.set(try JSONEncoder().encode(chord), forKey: "key." + action.rawValue)
        }
        UserDefaults.standard.addSuite(named: suite)
        defer {
            UserDefaults.standard.removeSuite(named: suite)
            defaults.removePersistentDomain(forName: suite)
        }
        guard UserDefaults.standard.bool(forKey: ClipPref.paused),
              TranslationEndpoint.savedURL == "https://translation.example.invalid/v1" else {
            throw AuditFailure("演示偏好未生效。")
        }

        let library = support.appendingPathComponent("Shoubian", isDirectory: true)
        let desk = OrganizerController(database: library.appendingPathComponent("organizer.sqlite"))
        let app = AppDelegate(organizer: desk)
        let menu = MenuPanel(defaults: defaults)
        menu.app = app
        defer {
            app.clip.shutdown()
            app.capture.shutdown()
            app.existingRelay?.shutdown()
            app.brightness.stop()
            app.shortcuts.shutdown()
        }
        let now = Date()
        try seedOrganizer(desk, now: now)
        let proof = try paperProof()
        try seedClipboard(at: library.appendingPathComponent("clipboard.sqlite"), image: proof, now: now)
        app.clip.refresh()
        try await waitUntil("演示剪贴板未加载完整。") { app.clip.history.count == 6 && app.clip.snippets.count == 3 }
        XCTAssertTrue(app.clip.history.contains { $0.text == "#0B8762" })
        XCTAssertEqual(Set(app.clip.snippets.map(\.group)), ["印刷", "工作坊", "布展"])
        seedPresentation(app, image: proof, defaults: defaults)
        let menuView = MenuContent(model: menu, app: app, keys: app.shortcuts, desk: desk, width: MenuPanel.preferredWidth)
        XCTAssertGreaterThan(NSHostingView(rootView: menuView.defaultAppStorage(defaults)).fittingSize.height, 0)
        XCTAssertNil(app.existingRelay, "打开快捷面板时应保持代理未初始化。")

        func captureWorkspace(_ name: String, ready: (NSWindow) async throws -> Void = { _ in }) async throws {
            for theme in Theme.allCases {
                let file = output.appendingPathComponent("workspace-\(name)-\(theme.rawValue).png")
                try await capture(WorkspaceView(app: app), width: Self.workspaceSize.width, height: Self.workspaceSize.height,
                                  theme: theme, defaults: defaults, file: file, ready: ready)
            }
        }
        for page in WorkspacePage.allCases {
            if page == .proxy {
                XCTAssertNil(app.existingRelay, "浏览工作台的其他页面时应保持代理未初始化。")
                try seedProxy(app.workspaceRelay, now: now)
            }
            if page == .transfer {
                // 快照只展示固定的演示信息，避免把当前电脑名称和临时连接密码放进验收材料。
                app.workspaceTransfer.deviceName = "工作室 Mac"
                app.workspaceTransfer.passcode = "246810"
            }
            XCTAssertTrue(app.navigate(to: page))
            if page == .organizer { XCTAssertTrue(desk.selectWorkspaceSection("笔记")) }
            try await captureWorkspace(String(describing: page)) { _ in
                if page == .brightness {
                    try await self.waitUntil("显示器亮度仍在读取。") {
                        app.brightness.rows.allSatisfy { $0.mode != .loading }
                    }
                }
            }
        }
        WorkspaceDestination.snippets.open(in: app)
        XCTAssertTrue(app.clip.showingSnippetLibrary)
        try await captureWorkspace("snippets")
        XCTAssertTrue(app.navigate(to: .transfer))
        let transfer = app.workspaceTransfer
        let first = TransferTrustedDevice(clientId: "one", name: "工作室手机", token: "fixture")
        let second = TransferTrustedDevice(clientId: "two", name: "平板电脑", token: "fixture-two")
        publish([first, second], to: transfer.$trustedDevices)
        publish([
            OutgoingTransferItem(fileName: "冬日装订课・封面打样与印厂交接清单.pdf", filePath: "/fixture/cover.pdf", size: 1950324),
            OutgoingTransferItem(fileName: "材料明细.xlsx", filePath: "/fixture/list.xlsx", size: 45260),
            OutgoingTransferItem(fileName: "线装本封面.png", filePath: "/fixture/cover.png", size: 987403,
                                 recipientID: first.id, deliveredTo: first.name)
        ], to: transfer.$outgoingTransfers)
        try await captureWorkspace("transfer-queue")
        publish([], to: transfer.$outgoingTransfers)
        publish([], to: transfer.$trustedDevices)
        WorkspaceDestination.clipboardHistory.open(in: app)
        let clips = app.clip.history
        try await captureWorkspace("clipboard-empty") { _ in
            // 视图出现时会重新读库，等首次刷新完成再提供独立的空态数据。
            self.publish([], to: app.clip.$history)
            try await Task.sleep(for: .milliseconds(35))
            XCTAssertTrue(app.clip.history.isEmpty)
        }
        publish(clips, to: app.clip.$history)
        XCTAssertTrue(app.navigate(to: .proxy))
        let relay = try XCTUnwrap(app.existingRelay)
        for (name, tab) in Self.proxyTabs {
            relay.page = tab
            try await captureWorkspace("proxy-" + name)
        }
        XCTAssertTrue(app.navigate(to: .organizer))
        // 只发布演示连接状态，不运行代理核心或改动系统代理。
        publish(true, to: relay.$starting)
        try await waitUntil("代理连接中的状态未同步。") { ProxyActivity(app) == .connecting }
        publish(false, to: relay.$starting)
        publish(true, to: relay.$active)
        try await waitUntil("代理已连接的状态未同步。") { ProxyActivity(app) == .connected }
        for (name, tab) in Self.organizerTabs {
            XCTAssertTrue(desk.selectWorkspaceSection(tab))
            try await captureWorkspace("organizer-" + name) { _ in
                if tab == "完成历史" {
                    try await self.waitUntil("未显示已完成待办的详情。") {
                        desk.items.contains { $0.id == desk.selection && $0.completed != nil }
                    }
                }
            }
        }
        XCTAssertTrue(app.navigate(to: .home))
        try await captureWorkspace("command-palette", ready: openCommandPalette)

        for (name, tab) in [("tools", MenuTab.toolbox), ("transfer", MenuTab.transfer)] {
            menu.selectTab(tab)
            if tab == .toolbox {
                let id = try XCTUnwrap(desk.recent.last?.id)
                desk.complete(id)
                XCTAssertEqual(desk.undoID, id)
            }
            for theme in Theme.allCases {
                try await capture(menuView, width: MenuPanel.preferredWidth, theme: theme, defaults: defaults,
                                  file: output.appendingPathComponent("menu-\(name)-\(theme.rawValue).png"))
            }
        }
        var meter = RelayTraffic()
        var history = [RelayTraffic]()
        var upload: Int64 = 0, download: Int64 = 0
        for second in 0..<60 {
            upload += Int64(85_000 + ((second * 8131) % 97_000))
            download += Int64(600_000 + ((second * 73_341) % 830_000))
            meter.record(upload: upload, download: download, time: Double(second))
            history.append(meter)
        }
        publish(meter, to: relay.$traffic)
        publish(history, to: relay.$trafficHistory)
        let ids = relay.library.queue
        relay.selectedNode = ids.first
        publish(Dictionary(uniqueKeysWithValues: zip(ids, [.measured(32), .measured(81), .timedOut])), to: relay.$nodeLatencies)
        if let last = ids.last { publish([last: Date().addingTimeInterval(120)], to: relay.$frozenUntil) }
        menu.begin("网络代理")
        for theme in Theme.allCases {
            try await capture(menuView, width: MenuPanel.preferredWidth, theme: theme, defaults: defaults,
                              file: output.appendingPathComponent("menu-proxy-\(theme.rawValue).png"))
        }
        menu.escape()
        menu.begin("搜索")
        menu.query = "代理"
        for theme in Theme.allCases {
            try await capture(menuView, width: MenuPanel.preferredWidth, theme: theme, defaults: defaults,
                              file: output.appendingPathComponent("menu-search-\(theme.rawValue).png"))
            for ready in [false, true] {
                let guide = PermissionOnboardingView(window: { nil }, read: {
                    PermissionState(screen: ready, microphone: ready ? .authorized : .notDetermined, accessibility: ready)
                }, defaults: defaults, onFinish: {})
                let state = ready ? "ready" : "permissions"
                let size = PermissionOnboardingView.preferredSize
                try await capture(guide, width: size.width, height: size.height, theme: theme, defaults: defaults,
                                  file: output.appendingPathComponent("onboarding-\(state)-\(theme.rawValue).png"))
            }
        }
        menu.escape()
        publish(false, to: relay.$active)
        try await waitUntil("代理断开后仍有活跃标记。") { ProxyActivity(app) == nil }
        let finderStore = FinderStore(directory: root)
        try finderStore.save(FinderPreferences(applications: []))
        let finderSource = FinderSettingsSource(store: { finderStore }, isEnabled: { true })
        for (name, title) in Self.settings {
            app.settingsPage = title
            for theme in Theme.allCases {
                try await capture(SettingsView(app: app, keys: app.shortcuts).environment(\.finderSettingsSource, finderSource),
                                  width: Self.settingsSize.width, height: Self.settingsSize.height,
                                  theme: theme, defaults: defaults, file: output.appendingPathComponent("settings-\(name)-\(theme.rawValue).png"))
            }
        }
        app.settingsPage = PreferencePage.shortcuts.rawValue
        for theme in Theme.allCases {
            app.requestedShortcut = .window(.topLeft)
            try await capture(SettingsView(app: app, keys: app.shortcuts), width: Self.settingsSize.width,
                              height: Self.settingsSize.height, theme: theme, defaults: defaults,
                              file: output.appendingPathComponent("settings-shortcut-search-\(theme.rawValue).png"))
            let provider = AIProvider(name: "", format: .chat, baseURL: "", model: "")
            let service = AIProviderEditor(provider: provider, preset: nil, startInCustomMode: true, store: AIServiceStore(defaults: defaults))
            try await capture(service, width: 490, theme: theme, defaults: defaults,
                              file: output.appendingPathComponent("settings-service-editor-\(theme.rawValue).png"))
        }
        app.settingsPage = "通用"
        for theme in Theme.allCases {
            let palette = HandworkTheme.shared
            palette.select(AccentPalette.defaultRGB)
            defer { palette.select(AccentPalette.defaultRGB) }
            let file = output.appendingPathComponent("settings-custom-accent-" + theme.rawValue + ".png")
            try await capture(SettingsView(app: app, keys: app.shortcuts), width: Self.settingsSize.width,
                              height: Self.settingsSize.height, theme: theme, defaults: defaults, file: file) { window in
                // 在同一扇已布局的窗口中换色，以验证现有视图会立即重绘。
                palette.select(0xA1309C)
                try await Task.sleep(for: .milliseconds(50))
                window.contentView?.layoutSubtreeIfNeeded()
            }
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: file)))
            var changed = 0
            // 只取主内容的上半部，排除自定义颜色选择器本身。
            for y in stride(from: 0, to: bitmap.pixelsHigh / 3, by: 2) {
                for x in stride(from: bitmap.pixelsWide / 4, to: bitmap.pixelsWide - 45, by: 2) {
                    if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                       c.redComponent > c.greenComponent + 0.15, c.blueComponent > c.greenComponent + 0.15 {
                        changed += 1
                    }
                }
            }
            XCTAssertGreaterThan(changed, 100, "选中的外观预览应立即显示自定义主题色")
        }
    }

    @MainActor
    private func openCommandPalette(in window: NSWindow) async throws {
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                 timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                 context: nil, characters: "k", charactersIgnoringModifiers: "k",
                                                 isARepeat: false, keyCode: UInt16(kVK_ANSI_K)))
        guard window.performKeyEquivalent(with: key) else { throw AuditFailure("工作台未响应 ⌘K。") }

        func containsSearchField(_ view: NSView) -> Bool {
            if let field = view as? NSTextField, field.accessibilityIdentifier() == "workspace.commandPalette.search" {
                return !field.isHiddenOrHasHiddenAncestor && !field.bounds.isEmpty
            }
            return view.subviews.contains(where: containsSearchField)
        }
        let host = try XCTUnwrap(window.contentView)
        try await waitUntil("命令面板的搜索框未显示。") {
            host.layoutSubtreeIfNeeded()
            return containsSearchField(host)
        }
    }

    @MainActor
    private func capture<Content: View>(_ view: Content, width: CGFloat, height: CGFloat? = nil,
                                        theme: Theme, defaults: UserDefaults, file: URL,
                                        ready: (NSWindow) async throws -> Void = { _ in }) async throws {
        let size = CGSize(width: width, height: height ?? 400)
        let isMenu = height == nil
        let style: NSWindow.StyleMask = isMenu ? .borderless : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.hasShadow = false
        window.isOpaque = !isMenu
        window.backgroundColor = isMenu ? .clear : NSColor(HandworkStyle.canvas)
        window.appearance = try XCTUnwrap(NSAppearance(named: theme.appearance))
        let content = view.defaultAppStorage(defaults)
            .environment(\.colorScheme, theme.scheme)
            .environment(\.displayScale, 2)
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .environment(\.appearsActive, true)
        let host = NSHostingView(rootView: content)
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        let logicalSize = CGSize(width: width, height: height ?? ceil(host.fittingSize.height))
        window.setContentSize(logicalSize)
        let surface = isMenu ? host : try XCTUnwrap(host.superview)
        // 给原生列表、滚动区域和视图的首次加载各自一次布局机会，窗口始终不置前。
        for _ in 0..<3 {
            surface.layoutSubtreeIfNeeded()
            surface.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await ready(window)
        surface.layoutSubtreeIfNeeded()
        surface.displayIfNeeded()
        CATransaction.flush()
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(surface.bounds.size, logicalSize, file.lastPathComponent)
        let rep = try XCTUnwrap(surface.bitmapImageRepForCachingDisplay(in: surface.bounds))
        let pixelsWide = Int(logicalSize.width * 2), pixelsHigh = Int(logicalSize.height * 2)
        let bitmap: NSBitmapImageRep
        if rep.pixelsWide == pixelsWide && rep.pixelsHigh == pixelsHigh {
            bitmap = rep
        } else {
            // 普通密度显示器也直接绘入双倍像素画布。
            bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
                                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        }
        bitmap.size = logicalSize
        surface.cacheDisplay(in: surface.bounds, to: bitmap)
        try verifyAppearance(bitmap, theme: theme, name: file.lastPathComponent)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: file, options: .atomic)
    }

    private func verifyAppearance(_ bitmap: NSBitmapImageRep, theme: Theme, name: String) throws {
        var tones = [CGFloat]()
        for y in stride(from: 8, to: bitmap.pixelsHigh, by: max(1, bitmap.pixelsHigh / 32)) {
            for x in stride(from: 8, to: bitmap.pixelsWide, by: max(1, bitmap.pixelsWide / 40)) {
                if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.9 {
                    tones.append(0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent)
                }
            }
        }
        guard let low = tones.min(), let high = tones.max(), high - low > 0.20 else {
            throw AuditFailure("\(name) 缺少可辨认的界面内容。")
        }
        let average = tones.reduce(0, +) / CGFloat(tones.count)
        guard (average > 0.5) == (theme == .light) else { throw AuditFailure("\(name) 的外观与文件名不符。") }
    }

    @MainActor
    private func waitUntil(_ message: String, check: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while !check() {
            guard ContinuousClock.now < deadline else { throw AuditFailure(message) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @MainActor
    private func seedOrganizer(_ desk: OrganizerController, now: Date) throws {
        let notes = [
            ("线装本工作坊手记", ["装订", "工作坊"], """
            ## 从一叠散页到一本书

            带大家先摸一摸纸的纹路。**顺纹对折**，书页翻起来才自然。

            ### 周六的桌面
            - 每桌留两把骨刀和一块软木垫
            - 蜡线剪到书脊长度的三倍
            - 把上一轮留下的纸边做成书签

            > 最后一针收在书背内侧，给封面留一点呼吸。
            """),
            ("雾青封面的打样记录", ["色样", "印刷"], """
            ## 自然光下看色

            **雾青**在棉纸上偏暖。请印厂保留这次油墨配方，再打一张厚卡对照。

            1. 保留原色样
            2. 加印素白和麦色两款底纸
            """),
            ("布展前的尺寸核对", ["布展", "交付"], """
            ## 东窗展台

            展签宽 **96 毫米**，书架后侧预留 12 厘米。

            - 靠窗处用矮架
            - 试读本平放在左手边
            """)
        ]
        var noteIDs = [UUID]()
        for (index, entry) in notes.enumerated() {
            var item = DeskItem(kind: .note, title: entry.0)
            item.tags = entry.1
            item.body = entry.2
            item.pinned = index == 0
            try desk.persist(item, existing: false)
            noteIDs.append(item.id)
        }
        let tasks = [
            ("寄出雾青封面的纸样", 0, 10, 30, "印刷", 1),
            ("校对窗边展台的三张展签", 0, 15, 0, "布展", 2),
            ("和阿禾确认蜡线用量", 1, 9, 45, "装订", 0),
            ("分装周六工作坊的材料包", 2, 14, 0, "工作坊", 0)
        ]
        let calendar = Calendar.current
        for (title, offset, hour, minute, tag, note) in tasks.reversed() {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: now))
            var item = DeskItem(kind: .todo, title: title)
            item.scheduled = try XCTUnwrap(calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day))
            item.tags = [tag]
            item.noteIDs = [noteIDs[note]]
            try desk.persist(item, existing: false)
        }
        let completedTasks = [
            ("确认雾青封面色样", "已在自然光下核对。留样放在色卡册的第二页。", -1, "印刷", 1),
            ("量好东窗展台", "书架后侧的留白已记入布展笔记。", -2, "布展", 2)
        ]
        for (title, body, offset, tag, note) in completedTasks {
            let date = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: now))
            let item = DeskItem(kind: .todo, title: title, body: body, created: date, completed: date,
                                tags: [tag], noteIDs: [noteIDs[note]])
            try desk.persist(item, existing: false)
        }
        desk.selection = noteIDs.first
    }

    private func seedClipboard(at database: URL, image: CGImage, now: Date) throws {
        let repo = ClipRepository(url: database)
        let records = [
            ("周六十点在东窗集合，先用素纸练一次四孔装订。", "信息"),
            ("#0B8762", "数码测色计"),
            ("https://example.org/studio/bookbinding", "Safari"),
            ("封面用 250 克棉纸，内页选米白书纸。", "备忘录"),
            ("成品 148 × 210 毫米，书脊留白 12 毫米。", "预览")
        ]
        for (index, entry) in records.enumerated() {
            try repo.record(entry.0, source: entry.1, now: now.addingTimeInterval(-Double(index * 19 + 5) * 60), days: 7, limit: 200)
        }
        let clip = try XCTUnwrap(ClipImage(data: try CapturePNG.encode(image)))
        try repo.record(clip, source: "色样册", now: now.addingTimeInterval(-16 * 60), days: 7, limit: 200)
        _ = try repo.saveSnippet(text: "请按实际尺寸打印，关闭「适合页面」，保留 3 毫米出血。", name: "出片说明", group: "印刷")
        _ = try repo.saveSnippet(text: "请带一张喜欢的旧纸。工具、线和内页都已准备好。", name: "工作坊行前短信", group: "工作坊")
        _ = try repo.saveSnippet(text: "展签贴在展品右侧，底边和书托对齐。", name: "展签摆放", group: "布展")
    }

    private func publish<Value>(_ value: Value, to stream: Published<Value>.Publisher) {
        var destination = stream
        Just(value).assign(to: &destination)
    }

    @MainActor
    private func seedPresentation(_ app: AppDelegate, image: CGImage, defaults: UserDefaults) {
        // 只给离屏视图发布样例状态，避免弹出置顶贴图或请求翻译。
        let pin = PinnedImage(RegionSnapshot(image: image, frame: CGRect(x: 0, y: 0, width: 240, height: 150)),
                              index: 1, defaults: defaults)
        pin.setHidden(true)
        pin.collection = app.capture.pins
        publish([pin], to: app.capture.pins.$pins)

        let editor = app.capture.workspaceTranslation
        editor.source = .english
        editor.target = .chinese
        editor.input = "Fold the paper along the grain. Leave a little space at the spine so the pages turn freely."
        publish([OCRBlock(text: "顺着纸纹折叠，在书脊处留一点余量，让书页自然翻动。", rect: .zero)], to: editor.model.$output)
        publish([
            TranslationModel.ServiceResult(id: UUID(), name: "工作室翻译", blocks: editor.model.output),
            TranslationModel.ServiceResult(id: UUID(), name: "校对模型", blocks: [
                OCRBlock(text: "沿纸纹折叠，在书脊位置稍留空隙，书页便能轻松翻动。", rect: .zero)
            ])
        ], to: editor.model.$results)
        publish(.ready, to: editor.model.$phase)
    }

    @MainActor
    private func seedProxy(_ relay: ProxyController, now: Date) throws {
        let samples = [("工作室专线", ["澄江 · 主线", "白鹭 · 备用"]), ("巡展协作", ["东岸 · 中转", "南山 · 备用"])]
        var library = RelayLibrary()
        for (index, sample) in samples.enumerated() {
            let nodes: [[String: Any]] = sample.1.enumerated().map { offset, name in
                ["name": name, "type": offset == 0 ? "http" : "socks5", "server": "node.example.invalid", "port": 8100 + index * 2 + offset]
            }
            let json = try JSONSerialization.data(withJSONObject: ["proxies": nodes])
            var source = try RelayImport.parse(json, source: UUID(), address: URL(string: "https://example.invalid/studio/\(index + 1)"), name: sample.0)
            source.updated = now.addingTimeInterval(-Double(index + 1) * 3600)
            library.replace(source)
        }
        guard library.nodes.count == 4 else { throw AuditFailure("演示订阅的四个节点未全部导入。") }
        library.queue = [library.nodes[0].id, library.nodes[2].id, library.nodes[1].id]
        library.rules = [try RelayRule(kind: .suffix, value: "studio.example", action: .direct)]
        library.presetActions["apple-update"] = .direct
        library.presetActions["github-copilot"] = .proxy
        // 走与正常启动一致的加载路径，同时建立订阅和节点索引。
        relay.load { library }
        XCTAssertEqual(relay.library.sources.count, 2)
        XCTAssertEqual(relay.library.queue, library.queue)
        XCTAssertEqual(relay.nodesByID.count, 4)
        relay.page = "订阅"
    }

    private func paperProof() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 480, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let colors = [(0.95, 0.92, 0.84), (0.14, 0.32, 0.27), (0.45, 0.63, 0.54), (0.82, 0.64, 0.40)]
        for (index, color) in colors.enumerated() {
            context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
            if index == 0 { context.fill(CGRect(x: 0, y: 0, width: 480, height: 300)) }
            else { context.fillEllipse(in: CGRect(x: 16 + (index - 1) * 145, y: 73, width: 158, height: 158)) }
        }
        return try XCTUnwrap(context.makeImage())
    }
}
