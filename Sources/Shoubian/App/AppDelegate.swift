import AppKit
import SwiftUI
import Carbon
import Combine
import FinderMenuKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, ObservableObject {
    let shortcuts = Shortcuts()
    let windows = WindowManager()
    let mouseScroll = MouseScrollReverser()
    let systemMetrics = SystemMetricsController.shared
    let fanControl = FanControlManager.shared
    private(set) lazy var cleaner = CleanerController.shared
    private var ignoresFrontApp = false
    let organizer: OrganizerController

    init(organizer: OrganizerController? = nil, transferController: TransferController? = nil) {
        self.organizer = organizer ?? OrganizerController()
        self.transferController = transferController
        super.init()
    }
    private var brightnessController: DisplayBrightness?
    var brightness: DisplayBrightness {
        if let brightnessController { return brightnessController }
        let controller = DisplayBrightness()
        brightnessController = controller
        return controller
    }
    private let menu = MenuPanel()
    private(set) lazy var capture = CaptureController()
    private(set) lazy var clip = ClipboardController()
    private lazy var recorder: RecordingController = {
        let r = RecordingController(downloads: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first)
        r.chooseRegion = { [weak self] done in self?.capture.chooseRecordingRegion(done) }
        r.cancelRegion = { [weak self] in self?.capture.cancelRecordingRegion() }
        r.onStateChange = { [weak self, weak r] in if let r { self?.recordState(r) } }
        clock = r.$seconds.map { Int($0) }.removeDuplicates().sink { [weak self, weak r] elapsed in
            if let r, r.isRecording { self?.recordState(r, elapsed: elapsed) }
        }
        return r
    }()
    private var usedRecorder = false
    private let networkObserver = SystemNetworkObserver()
    private var relay: ProxyController?
    private var relaySubscriptions = Set<AnyCancellable>()
    private var transferController: TransferController?
    private var windowObservers = [NSObjectProtocol]()
    private var pendingDockSync = false
    /// 仅返回已创建的代理控制器，不触发懒加载以保持低内存占用。
    var existingRelay: ProxyController? { relay }
    /// 仅返回已创建的局域网快传控制器，避免未启用时占用端口与内存。
    var existingTransfer: TransferController? { transferController }
    var workspaceTransfer: TransferController {
        if let transferController { return transferController }
        let controller = TransferController()
        controller.onRunningStateChange = { [weak self] active in
            self?.transferActive = active
        }
        transferController = controller
        return controller
    }
    var workspaceRecorder: RecordingController {
        usedRecorder = true
        return recorder
    }
    var workspaceRelay: ProxyController {
        if let relay { return relay }
        let controller = ProxyController()
        controller.configureBackgroundSampling(menuBarSpeedEnabled: menuRelaySpeed)
        relay = controller
        controller.$active.receive(on: DispatchQueue.main).sink { [weak self] active in
            self?.relayActive = active
            self?.refreshItem()
        }.store(in: &relaySubscriptions)
        controller.$starting.receive(on: DispatchQueue.main).sink { [weak self] starting in
            self?.relayStarting = starting
        }.store(in: &relaySubscriptions)
        controller.$traffic.map { sample -> MenuBarRates? in
            guard sample.available else { return nil }
            return MenuBarRates(upload: sample.uploadRate, download: sample.downloadRate)
        }.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] rates in
            self?.relayRates = rates
            self?.refreshItem()
        }.store(in: &relaySubscriptions)
        return controller
    }
    private(set) var workspaceWindow: NSWindow?
    private(set) var onboardingWindow: NSWindow?
    @Published private(set) var workspacePage: WorkspacePage = .home
    @Published var workspacePalettePresented = false
    private var awaitingFirstActivation = false
    private var pendingPermissionOnboarding = false
    private var openWorkspaceAfterOnboarding = false
    private var receivedFinderAction = false
    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
    private let prefs = UserDefaults.standard
    private var status: NSStatusItem?
    private(set) var settingsWindow: NSWindow?
    private var clock: AnyCancellable?
    private var quitPending = false
    @Published var recordActive = false
    @Published var recordPaused = false
    @Published var recordLabel = ""
    @Published private(set) var relayActive = false
    @Published private(set) var relayStarting = false
    @Published private(set) var transferActive = false
    @Published var settingsPage = "通用"
    @Published var requestedShortcut: ToolAction?
    @Published var settingMessage = ""
    @Published var disabled = Set<String>()
    @Published var appearance = "跟随系统"
    private struct StatusItemSnapshot: Equatable {
        let visible: Bool
        let recording: Bool
        let paused: Bool
        let label: String
        let showsName: Bool
        let relayRates: MenuBarRates?
        let metricsSnapshot: StatusBarRenderSnapshot?
    }
    private var lastStatusSnapshot: StatusItemSnapshot?
    private var relayRates: MenuBarRates?
    @Published var menuRelaySpeed = UserDefaults.standard.object(forKey: "menu.relaySpeed") as? Bool ?? true {
        didSet {
            prefs.set(menuRelaySpeed, forKey: "menu.relaySpeed")
            relay?.configureBackgroundSampling(menuBarSpeedEnabled: menuRelaySpeed)
            refreshItem()
        }
    }
    @Published var menuTitle = false {
        didSet {
            guard oldValue != menuTitle else { return }
            prefs.set(menuTitle, forKey: "menu.title")
            refreshItem()
        }
    }
    @Published var hideDockOnMinimize = UserDefaults.standard.bool(forKey: "dock.hideWhenBackground") {
        didSet {
            guard oldValue != hideDockOnMinimize else { return }
            prefs.set(hideDockOnMinimize, forKey: "dock.hideWhenBackground")
            syncDockVisibility()
        }
    }
    @Published var selectionTranslationIcon = UserDefaults.standard.bool(forKey: "capture.translation.selectionIcon") {
        didSet {
            guard oldValue != selectionTranslationIcon else { return }
            prefs.set(selectionTranslationIcon, forKey: "capture.translation.selectionIcon")
            syncSelectionTranslationIcon()
        }
    }
    let modules = ["快捷剪贴板","截图与贴图","本机翻译","待办与笔记","录屏与录音","空间清理","风扇与散热","网络代理","窗口管理","显示器亮度","局域网快传"]

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier:id).contains(where: {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated && $0.launchDate ?? Date() < (NSRunningApplication.current.launchDate ?? Date())
        }) {
            AppLog.info("App", "检测到已有旧实例运行，当前实例退出", sync: true)
            NSApp.terminate(nil); return
        }
        AppLog.info("App", "应用启动",
                    metadata: ["version": SettingsDiagnostics.appVersion,
                               "system": SettingsDiagnostics.systemVersion,
                               "arch": SettingsDiagnostics.architecture,
                               "bundle": Bundle.main.bundlePath,
                               "logDir": AppLog.defaultUserLogDirectory.path])
        disabled = Set(prefs.stringArray(forKey:"modules.disabled") ?? [])
        appearance = prefs.string(forKey:"appearance") ?? "跟随系统"; applyAppearance()
        menuTitle = prefs.bool(forKey:"menu.title")
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        status = item
        item.button?.target = self; item.button?.action = #selector(toggleMenu); item.button?.setAccessibilityLabel(PuarBrand.name)
        wireSystemMetricsAndFanControl()
        refreshItem()
        makeMainMenu()
        menu.app = self
        menu.openMain = { [weak self] in self?.showWorkspace() }
        clip.openPreferences = { [weak self] in self?.showSettings(page: "剪贴板") }
        clip.openSnippetLibrary = { [weak self] in self?.showWorkspace(.clipboard) }
        capture.resumeWorkspaceTranslation = { [weak self] in self?.showWorkspace(.translation) }
        capture.openPreferences = { [weak self] in self?.showSettings(page: "翻译") }
        shortcuts.observeMenus()
        shortcuts.invoke = { [weak self] action in
            guard let self else { return }
            if let menu = self.shortcuts.trackingMenu {
                if action == .capture || action == .regionTranslation || action == .regionOCR {
                    self.capture.menuToDismiss = menu
                } else {
                    menu.cancelTrackingWithoutAnimation()
                }
            }
            self.invoke(action)
        }
        windows.enabled = enabled(.window(.left))
        windows.onIgnoredChange = { [weak self] in self?.refreshWindowBindings() }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(frontAppChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(retryBindings), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(systemWillSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(systemDidWake), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(screensDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(screensDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        observeWindowVisibilityForDock()
        networkObserver.onPathChanged = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.existingTransfer?.networkPathChanged() }
        }
        networkObserver.start()
        refreshWindowBindings()
        capture.didCopyImage = { [weak self] in self?.clip.poll() }
        capture.translationEnabled = { [weak self] in self?.enabled(.translate) == true }
        capture.selectionTranslation.copyStarted = { [weak self] in self?.clip.beginSelectionCopy() }
        capture.selectionTranslation.copyFinished = { [weak self] in self?.clip.endSelectionCopy(restoredChange: $0) }
        capture.recordingEnabled = { [weak self] in
            guard let self else { return false }
            return self.enabled(.recording) && (!self.usedRecorder || !self.recorder.isBusy)
        }
        capture.recordSelection = { [weak self] screen, rect, onCancel in
            self?.workspaceRecorder.configureRecording(audio: false, selection: (screen, rect), onCancel: onCancel)
        }
        wireClipboardActions()
        clip.setFeatureEnabled(enabled(.clipboard))
        syncSelectionTranslationIcon()
        if enabled(.proxy), prefs.bool(forKey:"relay.automatic") { workspaceRelay.resumeSync() }
        if enabled(.transfer), TransferController.savedAutoStartEnabled() { workspaceTransfer.start() }
        if SystemRelay.pending {
            // 恢复代理设置时，在 SystemConfiguration 锁内核对归属，保留其他程序所做的更改。
            do {
                try SystemRelay.restore()
                AppLog.info("SystemProxy", "启动时已自动恢复上次残留的系统代理设置")
            } catch {
                AppLog.warn("SystemProxy", "启动时未能自动恢复上次系统代理设置", metadata: ["error": error.localizedDescription])
                settingMessage = "上次系统代理设置待核对。请打开网络代理处理。"; item.button?.toolTip = settingMessage
            }
        }
        if !Self.isRunningTests, enabled(.proxy), ProxyController.savedResumeOnLaunch(defaults: prefs) {
            let relay = workspaceRelay
            relay.load()
            if !relay.readError, (!relay.library.queue.isEmpty || relay.route == .direct) {
                AppLog.info("Proxy", "启动时按上次状态自动恢复代理连接",
                            metadata: ["access": relay.access.rawValue, "route": relay.route.rawValue])
                relay.start()
            }
        }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let launchKind = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
        let isLogin = launchKind == OSType(keyAELaunchedAsLogInItem) ||
            event?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil ||
            CommandLine.arguments.contains("--login-launch")
        if isLogin && !systemMetrics.showAtLaunch {
            systemMetrics.enabled = false
        }
        if !isLogin && !receivedFinderAction {
            let needsOnboarding = !Self.isRunningTests && PermissionOnboardingStore.shouldShowOnLaunch(state: .current(), defaults: prefs)
            pendingPermissionOnboarding = needsOnboarding
            // 后台启动时等到首次进入前台再显示界面，登录项启动时保持安静。
            awaitingFirstActivation = true
            if NSApp.isActive { presentInitialWindow() }
        }
        scheduleDockVisibilitySync()
        AppUpdater.shared.checkSilentlyIfNeeded()
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        mouseScroll.refresh()
        if awaitingFirstActivation { presentInitialWindow() }
    }
    private func presentInitialWindow() {
        awaitingFirstActivation = false
        if pendingPermissionOnboarding {
            pendingPermissionOnboarding = false
            showPermissionOnboarding(openWorkspaceOnFinish: true)
        } else {
            showWorkspace()
        }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "puar-finder" {
            receivedFinderAction = true
            awaitingFirstActivation = false
            if let id = FinderStore.requestID(url) {
                Task { [weak self] in
                    await FinderHost.perform(id) { files in self?.handleFinderSendToPhone(files) }
                }
            } else if url.host == "settings" {
                showSettings(page: "右键助手")
            }
        }
    }
    private func makeMainMenu() {
        let bar = NSMenu()
        let appItem = NSMenuItem(), appMenu = NSMenu()
        appMenu.addItem(withTitle:"打开主界面", action:#selector(openWorkspace), keyEquivalent:"0").target = self
        appMenu.addItem(withTitle:"打开快捷面板", action:#selector(toggleMenu), keyEquivalent:"").target = self
        appMenu.addItem(withTitle:"权限引导…", action:#selector(openPermissionOnboarding), keyEquivalent:"").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"设置…",action:#selector(openSettings),keyEquivalent:",").target = self
        appMenu.addItem(withTitle:"检查更新…",action:#selector(checkForUpdates),keyEquivalent:"").target = self
        appMenu.addItem(withTitle:"退出 " + PuarBrand.name,action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        appItem.submenu = appMenu; bar.addItem(appItem)
        let edit = NSMenu(title:"编辑")
        for (label, selector, key) in [("撤销","undo:","z"),("重做","redo:","Z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:label,action:Selector(selector),keyEquivalent:key)
        }
        let item = NSMenuItem(); item.submenu = edit; bar.addItem(item)
        let viewItem = NSMenuItem(), viewMenu = NSMenu(title: "视图")
        for page in WorkspacePage.allCases {
            let item = viewMenu.addItem(withTitle: page.rawValue, action: #selector(selectWorkspacePage(_:)),
                                        keyEquivalent: page.shortcutKey)
            item.representedObject = page
            item.target = self
        }
        viewItem.submenu = viewMenu; bar.addItem(viewItem)
        let windowItem = NSMenuItem(), windowMenu = NSMenu(title:"窗口")
        windowMenu.addItem(withTitle:"关闭窗口", action:#selector(NSWindow.performClose(_:)), keyEquivalent:"w")
        windowItem.submenu = windowMenu; bar.addItem(windowItem)
        NSApp.mainMenu = bar
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWorkspace()
        return true
    }
    @objc private func openWorkspace() { showWorkspace() }
    @objc private func openPermissionOnboarding() { showPermissionOnboarding(openWorkspaceOnFinish: false) }
    private var acceptsWorkspacePageShortcut: Bool {
        guard let window = workspaceWindow else { return false }
        return window.isKeyWindow && window.attachedSheet == nil && NSApp.modalWindow == nil && !workspacePalettePresented
    }
    @objc private func selectWorkspacePage(_ item: NSMenuItem) {
        guard acceptsWorkspacePageShortcut, let page = item.representedObject as? WorkspacePage else { return }
        navigate(to: page)
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(selectWorkspacePage(_:)) else { return true }
        item.state = (item.representedObject as? WorkspacePage) == workspacePage ? .on : .off
        return acceptsWorkspacePageShortcut
    }
    @objc private func toggleMenu() {
        awaitingFirstActivation = false
        menu.toggle(status?.button)
    }
    @objc private func openSettings() { showSettings() }
    @objc private func checkForUpdates() {
        showSettings(page: "关于")
        Task { await AppUpdater.shared.checkForUpdates() }
    }
    func enabled(_ a: ToolAction) -> Bool { !disabled.contains(a.module) }
    func hotKeyEnabled(_ action: ToolAction) -> Bool {
        if case .window = action, ignoresFrontApp { return false }
        return enabled(action)
    }
    private func refreshWindowBindings() {
        ignoresFrontApp = windows.ignored[NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""] != nil
        shortcuts.sync(hotKeyEnabled)
    }
    @objc private func frontAppChanged(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let ignore = windows.ignored[app?.bundleIdentifier ?? ""] != nil
        if ignore != ignoresFrontApp {
            ignoresFrontApp = ignore
            shortcuts.sync(hotKeyEnabled)
        }
    }
    @objc func retryBindings() { shortcuts.sync(hotKeyEnabled) }
    @objc private func systemWillSleep(_ note: Notification) {
        AppLog.info("System", "系统进入休眠", metadata: ["relayActive": String(relayActive)])
        existingTransfer?.setDiscoveryPaused(true)
        systemMetrics.setSystemSleeping(true)
        fanControl.shutdownRestoreSystemAuto()
    }
    @objc private func systemDidWake(_ note: Notification) {
        AppLog.info("System", "系统已唤醒", metadata: ["relayActive": String(relayActive)])
        mouseScroll.refresh(rebuild: true)
        existingTransfer?.setDiscoveryPaused(false)
        existingTransfer?.refreshNetwork()
        systemMetrics.setSystemSleeping(false)
    }
    @objc private func screensDidSleep(_ note: Notification) {
        AppLog.debug("System", "显示器已休眠")
        existingTransfer?.setDiscoveryPaused(true)
        systemMetrics.setSystemSleeping(true)
    }
    @objc private func screensDidWake(_ note: Notification) {
        AppLog.debug("System", "显示器已唤醒")
        existingTransfer?.setDiscoveryPaused(false)
        systemMetrics.setSystemSleeping(false)
    }
    func invoke(_ action: ToolAction) {
        guard enabled(action) else { return }
        awaitingFirstActivation = false
        switch action {
        case .window(let command): windows.perform(command, on: NSWorkspace.shared.frontmostApplication)
        case .menu: menu.toggle(status?.button, startInSearch: true)
        case .clipboard: clip.show()
        case .capture: capture.startCapture()
        case .regionTranslation: capture.startRegionTranslation()
        case .regionOCR: capture.startRegionOCR()
        case .translate: capture.translateClipboard()
        case .selectionTranslation: translateSelection(in: NSWorkspace.shared.frontmostApplication)
        case .pins: capture.showPins()
        case .todo: openOrganizer("待办")
        case .notes: openOrganizer("笔记")
        case .recording, .audioRecording: handleRecordingShortcut(audio: action == .audioRecording)
        case .brightness: showWorkspace(.brightness)
        case .cleaner: showWorkspace(.cleaner)
        case .fanControl: showWorkspace(.fanControl)
        case .proxy:
            showWorkspace(.proxy)
        case .transfer:
            showWorkspace(.transfer)
        }
    }
    func translateSelection(in application: NSRunningApplication?) {
        guard enabled(.selectionTranslation) else { return }
        awaitingFirstActivation = false
        capture.selectionTranslation.translate(in: application)
    }
    private func wireClipboardActions() {
        clip.onTranslate = enabled(.translate) ? { [weak self] text, done in
            guard let self else { done(); return }
            self.capture.translateText(text,onReturn:done)
        } : nil
        clip.onTodo = enabled(.todo) ? { [weak self] text, done in
            guard let self else { done(); return }
            self.organizer.draft(text,returnToCaller:done)
        } : nil
    }
    func changeModule(_ name: String, on: Bool) {
        if !on, name == ToolAction.transfer.module, existingTransfer?.hasTransfersInProgress == true {
            settingMessage = "有文件正在快传，请等待传完或先停止传输。"
            return
        }
        if !on, name == "待办与笔记", !organizer.canLeaveWorkspace() { return }
        if !on, name == "截图与贴图", !capture.canLeaveEditors(includingPins: true) { return }
        if !on, name == "本机翻译", !capture.requestCloseTranslationTools() { return }
        if !on, name == "录屏与录音", usedRecorder && !recorder.canDisable { settingMessage = "请先结束录制或完成保存操作。"; return }
        if !on, name == "网络代理", relay?.active == true || relay?.starting == true { settingMessage = "请先断开代理连接。"; return }
        if on { disabled.remove(name) } else { disabled.insert(name) }
        prefs.set(disabled.sorted(),forKey:"modules.disabled")
        if !on && name == ToolAction.brightness.module {
            brightnessController?.stop()
            brightnessController = nil
        }
        if name == "窗口管理" { windows.enabled = on }
        shortcuts.sync(hotKeyEnabled); clip.setFeatureEnabled(enabled(.clipboard)); wireClipboardActions()
        syncSelectionTranslationIcon()
        if !on && name == "录屏与录音" && usedRecorder { recorder.hide() }
        if !on && name == "截图与贴图" { capture.closeCaptureTools() }
        if name == "网络代理" {
            if on, prefs.bool(forKey:"relay.automatic") {
                workspaceRelay.resumeSync()
            } else if !on { relay?.closeWindow() }
        }
        if name == "局域网快传", !on {
            existingTransfer?.stop()
        }
        if name == "风扇与散热", !on {
            fanControl.selectMode(.quiet)
        }
        AppLog.info("App", "模块状态变更", metadata: ["module": name, "enabled": String(on)])
        settingMessage = ""
    }
    func pauseRecording() { if usedRecorder { recorder.pauseOrResume() } }
    func stopRecording() { if usedRecorder { recorder.stop() } }
    /// 响应录屏/录音全局快捷键：录制进行中再次按下则直接结束并自动保存，未录制时启动对应流程。
    func handleRecordingShortcut(audio: Bool) {
        guard enabled(.recording) else { return }
        let controller = workspaceRecorder
        if controller.isRecording {
            let sameKind = (controller.mode == .audio) == audio
            if sameKind && controller.stage != .stopping {
                controller.stop(autoSave: true)
            } else {
                controller.show()
            }
            return
        }
        beginRecording(audio: audio)
    }
    func beginRecording(audio: Bool, fromWorkspace: Bool = false) {
        guard enabled(.recording) else { return }
        let controller = workspaceRecorder
        if controller.isBusy { controller.show(); return }
        let previous = fromWorkspace ? workspaceWindow : nil
        previous?.orderOut(nil)
        controller.configureRecording(audio: audio) { [weak previous] in
            if NSApp.isActive { previous?.makeKeyAndOrderFront(nil) }
            else { previous?.orderBack(nil) }
        }
    }
    private func recordState(_ r: RecordingController, elapsed: Int? = nil) {
        let active = r.isRecording && r.stage != .stopping
        let seconds = elapsed ?? Int(r.seconds)
        let label: String
        switch r.stage {
        case .countdown, .starting: label = "准备录制"
        case .pausing: label = "正在暂停"
        case .running, .paused:
            let time = String(format: "%02d:%02d", seconds / 60, seconds % 60)
            label = (r.stage == .running ? "录制 " : "已暂停 ") + time
        default: label = ""
        }
        if recordActive != active { recordActive = active }
        if recordPaused != r.isPaused { recordPaused = r.isPaused }
        if recordLabel != label { recordLabel = label }
        refreshItem()
    }
    private func wireSystemMetricsAndFanControl() {
        systemMetrics.onSnapshotChanged = { [weak self] _ in
            self?.refreshItem()
        }
        systemMetrics.$liveMetrics
            .receive(on: DispatchQueue.main)
            .sink { [weak self] live in
                guard let self, !Self.isRunningTests else { return }
                if live.cpuTemperatureCelsius != nil || !live.fans.isEmpty {
                    self.fanControl.ingestMetrics(temperature: live.cpuTemperatureCelsius, fans: live.fans)
                }
            }
            .store(in: &relaySubscriptions)

        var cachedFanSupport: (ready: Bool, timestamp: TimeInterval)?
        fanControl.isPrivilegedHelperReady = {
            let now = ProcessInfo.processInfo.systemUptime
            if let cached = cachedFanSupport, now - cached.timestamp < (cached.ready ? 5.0 : 1.5) {
                return cached.ready
            }
            let ready = RelayHelperClient.shared.supportsFanControl(timeout: 0.4)
            cachedFanSupport = (ready, now)
            return ready
        }
        fanControl.installPrivilegedHelper = {
            try await RelayHelperClient.shared.install(from: RelayHelperClient.bundledHelperURL())
            cachedFanSupport = nil
        }
        fanControl.privilegedExecutor = { command in
            try await Task.detached(priority: .userInitiated) {
                _ = try RelayHelperClient.shared.setFanControl(
                    manual: command.manual,
                    targetRPMByIndex: command.targetRPMByIndex
                )
            }.value
        }
    }

    func refreshItem() {
        guard let item = status, let button = item.button else { return }
        let metricsSnap = systemMetrics.renderSnapshot
        // 录制进行中时始终保持状态栏可见，避免用户找不到结束录制的入口。
        let effectiveVisible = recordActive || metricsSnap.isStatusItemVisible
        if item.isVisible != effectiveVisible {
            item.isVisible = effectiveVisible
        }
        let rates = menuRelaySpeed && relayActive ? relayRates : nil
        let activeMetrics: StatusBarRenderSnapshot? = (!metricsSnap.isLogoOnly && !metricsSnap.items.isEmpty) ? metricsSnap : nil
        let snapshot = StatusItemSnapshot(
            visible: effectiveVisible,
            recording: recordActive,
            paused: recordPaused,
            label: recordLabel,
            showsName: menuTitle,
            relayRates: rates,
            metricsSnapshot: activeMetrics
        )
        guard snapshot != lastStatusSnapshot else { return }
        lastStatusSnapshot = snapshot
        guard effectiveVisible else { return }
        MenuBarIcon.update(button, recording: recordActive, paused: recordPaused,
                           label: recordLabel, showsName: menuTitle,
                           relayRates: rates, metricsSnapshot: activeMetrics)
    }
    func applyAppearance() {
        NSApp.appearance = appearance == "跟随系统" ? nil : NSAppearance(named:appearance == "深色" ? .darkAqua : .aqua)
        prefs.set(appearance,forKey:"appearance")
    }
    @discardableResult
    func navigate(to page: WorkspacePage) -> Bool {
        guard workspacePage != page else { return true }
        guard workspaceWindow?.attachedSheet == nil else { return false }
        if workspacePage == .organizer, !organizer.canLeaveWorkspace() { return false }
        workspacePage = page
        workspaceWindow?.title = page == .home ? PuarBrand.name : page.rawValue
        return true
    }

    func showWorkspace(_ page: WorkspacePage? = nil) {
        awaitingFirstActivation = false
        menu.close(restore: false)
        if workspaceWindow == nil {
            let window = makeWorkspaceWindow(title: PuarBrand.name, size: NSSize(width: 960, height: 630),
                                             minimum: NSSize(width: 760, height: 500), autosave: "Workspace")
            window.delegate = self
            workspaceWindow = window
            window.contentView = NSHostingView(rootView: WorkspaceView(app: self))
        }
        if let page { navigate(to: page) }
        present(workspaceWindow)
    }

    /// 处理访达右键「快传到手机」：已连接在线手机时直接发送，未连接时自动弹出连接手机页面。
    func handleFinderSendToPhone(_ urls: [URL]) {
        if !enabled(.transfer) {
            changeModule(ToolAction.transfer.module, on: true)
        }
        let controller = workspaceTransfer
        let added = controller.enqueueOutgoingFiles(urls)
        // 如果当前没有活跃连接的手机，或未能识别可发文件，自动弹出快传连接页面方便用户扫码或点选连接。
        if !controller.lastBatchAssigned || added == 0 {
            showWorkspace(.transfer)
        }
    }

    func openOrganizer(_ section: String, selection: UUID? = nil, newNote: Bool = false) {
        guard enabled(.todo) else { return }
        showWorkspace(.organizer)
        guard workspacePage == .organizer, workspaceWindow?.attachedSheet == nil,
              organizer.selectWorkspaceSection(section, selection: selection) else { return }
        if newNote { organizer.pendingEdit = DeskItem(kind: .note, title: "") }
    }

    func captureFromWorkspace(_ action: ToolAction) {
        guard enabled(action), [.capture, .regionTranslation, .regionOCR].contains(action),
              let window = workspaceWindow, window.attachedSheet == nil else { return }
        window.orderOut(nil)
        // 等待窗口服务器移除工作台后再截取桌面。
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.workspaceWindow === window else { return }
            let restore: () -> Void = { [weak self, weak window] in
                guard let window, self?.workspaceWindow === window else { return }
                if NSApp.isActive { window.makeKeyAndOrderFront(nil) }
                else { window.orderBack(nil) }
            }
            guard self.enabled(action) else { restore(); return }
            switch action {
            case .capture: self.capture.startCapture(onCancel: restore)
            case .regionOCR: self.capture.startRegionOCR(onCancel: restore)
            case .regionTranslation: self.capture.startRegionTranslation(onCancel: restore)
            default: restore()
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === settingsWindow { return AIServiceStore.shared.canLeaveEditors() }
        return sender !== workspaceWindow || workspacePage != .organizer || organizer.canLeaveWorkspace()
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === workspaceWindow {
            workspaceWindow = nil
            workspacePage = .home
            workspacePalettePresented = false
            window.contentView = nil
            window.delegate = nil
            MemoryRelief.releaseUnusedHeap()
        } else if let window = notification.object as? NSWindow, window === settingsWindow {
            settingsWindow = nil
            window.contentView = nil
            window.delegate = nil
            MemoryRelief.releaseUnusedHeap()
        } else if let window = notification.object as? NSWindow, window === onboardingWindow {
            let shouldOpenWorkspace = openWorkspaceAfterOnboarding
            openWorkspaceAfterOnboarding = false
            onboardingWindow = nil
            window.contentView = nil
            window.delegate = nil
            if shouldOpenWorkspace && workspaceWindow == nil {
                showWorkspace()
            } else {
                MemoryRelief.releaseUnusedHeap()
            }
        }
    }

    /// 显示独立的权限分步引导面板，并在完成后按需平滑进入工作台。
    func showPermissionOnboarding(openWorkspaceOnFinish: Bool = false) {
        awaitingFirstActivation = false
        menu.close(restore: false)
        if let existing = onboardingWindow {
            openWorkspaceAfterOnboarding = openWorkspaceAfterOnboarding || openWorkspaceOnFinish
            present(existing)
            return
        }
        openWorkspaceAfterOnboarding = openWorkspaceOnFinish
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: PermissionOnboardingView.preferredSize),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = PuarBrand.name + " 权限引导"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(HandworkStyle.canvas)
        window.delegate = self
        window.contentView = NSHostingView(
            rootView: PermissionOnboardingView(
                window: { [weak window] in window },
                defaults: prefs,
                onFinish: { [weak self] in self?.finishPermissionOnboarding() }
            )
        )
        window.center()
        onboardingWindow = window
        present(window)
    }

    private func finishPermissionOnboarding() {
        let shouldOpenWorkspace = openWorkspaceAfterOnboarding
        openWorkspaceAfterOnboarding = false
        onboardingWindow?.close()
        onboardingWindow = nil
        if shouldOpenWorkspace {
            showWorkspace()
        }
    }

    func showShortcutSettings(for action: ToolAction) {
        guard settingsWindow?.attachedSheet == nil else { present(settingsWindow); return }
        requestedShortcut = action
        showSettings(page: PreferencePage.shortcuts.rawValue)
    }

    func showSettings(page: String? = nil) {
        awaitingFirstActivation = false
        guard settingsWindow?.attachedSheet == nil else { present(settingsWindow); return }
        if let page { settingsPage = page; settingMessage = "" }
        if settingsWindow == nil {
            let window = makeWorkspaceWindow(title: PuarBrand.name + " 设置", size: NSSize(width: 840, height: 620),
                                             minimum: NSSize(width: 610, height: 390), autosave: "HandworkSettings")
            window.delegate = self
            window.contentView = NSHostingView(rootView: SettingsView(app: self, keys: shortcuts))
            settingsWindow = window
        }
        present(settingsWindow)
    }

    private func makeWorkspaceWindow(title: String, size: NSSize, minimum: NSSize, autosave: String) -> NSWindow {
        let window = WorkspaceManagedWindow(contentRect: NSRect(origin: .zero, size: size),
                                            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                            backing: .buffered, defer: false)
        window.shouldHideToMenuBarOnMinimize = { [weak self] in self?.hideDockOnMinimize == true }
        window.onHidToMenuBar = { [weak self] in self?.scheduleDockVisibilitySync() }
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.contentMinSize = minimum
        window.backgroundColor = NSColor(HandworkStyle.canvas)
        window.center()
        window.setFrameAutosaveName(autosave)
        return window
    }

    private func present(_ window: NSWindow?) {
        let wasAccessory = NSApp.activationPolicy() != .regular
        if wasAccessory {
            _ = NSApp.setActivationPolicy(.regular)
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if wasAccessory {
            DispatchQueue.main.async { [weak window] in
                guard let window, window.isVisible else { return }
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func syncSelectionTranslationIcon() {
        capture.setSelectionIconEnabled(!Self.isRunningTests && enabled(.selectionTranslation) && selectionTranslationIcon)
    }

    static func isStandardAppWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled) && window.level == .normal
    }

    func hasVisibleStandardWindow(excluding closingWindow: NSWindow? = nil) -> Bool {
        NSApp.windows.contains { window in
            window !== closingWindow && Self.isStandardAppWindow(window) && window.isVisible && !window.isMiniaturized
        }
    }

    func shouldShowDockIcon(excluding closingWindow: NSWindow? = nil) -> Bool {
        if !hideDockOnMinimize || awaitingFirstActivation || pendingPermissionOnboarding {
            return true
        }
        return hasVisibleStandardWindow(excluding: closingWindow)
    }

    func syncDockVisibility(excluding closingWindow: NSWindow? = nil) {
        let mainVisible = hasVisibleStandardWindow(excluding: closingWindow)
        systemMetrics.setMainWindowVisible(mainVisible)
        let target: NSApplication.ActivationPolicy = shouldShowDockIcon(excluding: closingWindow) ? .regular : .accessory
        if NSApp.activationPolicy() != target {
            _ = NSApp.setActivationPolicy(target)
        }
    }

    func scheduleDockVisibilitySync(excluding closingWindow: NSWindow? = nil) {
        if let closingWindow {
            syncDockVisibility(excluding: closingWindow)
            return
        }
        guard !pendingDockSync else { return }
        pendingDockSync = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingDockSync = false
            self.syncDockVisibility()
        }
    }

    private func observeWindowVisibilityForDock() {
        let localCenter = NotificationCenter.default
        windowObservers.append(localCenter.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow, Self.isStandardAppWindow(window) else { return }
                self.syncDockVisibility()
            }
        })
        windowObservers.append(localCenter.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow, Self.isStandardAppWindow(window) else { return }
                self.syncDockVisibility()
            }
        })
        windowObservers.append(localCenter.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow, Self.isStandardAppWindow(window) else { return }
                if self.hideDockOnMinimize {
                    window.orderOut(nil)
                }
                self.scheduleDockVisibilitySync()
            }
        })
        windowObservers.append(localCenter.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow, Self.isStandardAppWindow(window) else { return }
                self.scheduleDockVisibilitySync(excluding: window)
            }
        })
    }

    private func prepareDockForAlert() {
        if NSApp.activationPolicy() != .regular {
            _ = NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func reset() {
        prepareDockForAlert()
        defer { scheduleDockVisibilitySync() }
        let ask = NSAlert(); ask.messageText = "恢复 Puar 偏好设置？"
        ask.informativeText = "恢复外观、模块与快捷键，关闭剪贴板采集和直接粘贴。保留已有资料、历史保留期限、容量和排除应用。"
        ask.addButton(withTitle:"取消"); ask.addButton(withTitle:"恢复默认")
        guard ask.runModal() == .alertSecondButtonReturn else { return }
        appearance = "跟随系统"; applyAppearance(); menuTitle = false
        hideDockOnMinimize = false
        selectionTranslationIcon = false
        HandworkTheme.shared.select(AccentPalette.defaultRGB)
        TodoPriorityTheme.shared.resetToDefault()
        menuRelaySpeed = true
        for name in modules { changeModule(name,on:true) }
        let keysReset = shortcuts.restoreDefaults()
        shortcuts.sync(hotKeyEnabled)
        windows.dragEnabled = true
        windows.restoreOnDrag = true
        mouseScroll.reset()
        clip.resetInteractionPreferences()
        prefs.removeObject(forKey:"capture.translation.target"); prefs.removeObject(forKey:"menu.collapsed")
        settingMessage = keysReset ? "已恢复默认偏好。" : "有默认组合键已被占用，快捷键保留原设置。"
    }
    private func canLeaveQuickTodos() -> Bool {
        let hasMenuDraft = !menu.quick.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard organizer.hasQuickTodo || hasMenuDraft else { return true }
        prepareDockForAlert()
        let alert = NSAlert()
        alert.messageText = "还有未添加的待办"
        alert.informativeText = "退出会丢失输入框里尚未添加的内容。"
        alert.addButton(withTitle: "继续编辑").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "仍要退出").hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { return true }
        if !enabled(.todo) {
            showWorkspace(.organizer)
        } else if organizer.hasQuickTodo {
            if workspacePage == .home { showWorkspace(.home) }
            else { openOrganizer("待办") }
        } else {
            menu.close(restore: false)
            menu.toggle(status?.button)
            menu.begin("待办")
        }
        scheduleDockVisibilitySync()
        return false
    }

    /// 判断本次退出是否需要因局域网快传未完成任务弹窗拦截；应用更新重启优先级更高，不得被快传阻断。
    func shouldPromptForPendingTransfers(forUpdate: Bool) -> Bool {
        guard !forUpdate, let transfer = existingTransfer else { return false }
        return transfer.hasPendingTransfers
    }

    private func confirmReadyToTerminate(forUpdate: Bool = false) -> Bool {
        if usedRecorder, !recorder.canLeaveSavePanel() { return false }
        guard AIServiceStore.shared.canLeaveEditors() else {
            present(settingsWindow?.attachedSheet ?? settingsWindow)
            return false
        }
        guard canLeaveQuickTodos(), capture.canLeaveEditors(includingPins: true),
              capture.canLeaveTranslationDrafts(), clip.canQuit(), organizer.canQuit() else {
            scheduleDockVisibilitySync()
            return false
        }
        if shouldPromptForPendingTransfers(forUpdate: forUpdate) {
            prepareDockForAlert()
            let alert = NSAlert()
            alert.messageText = "快传还有未完成的文件"
            alert.informativeText = "退出将停止传输并清空待发队列，原文件会保留。"
            alert.addButton(withTitle: "继续传输")
            alert.addButton(withTitle: "仍要退出")
            guard alert.runModal() == .alertSecondButtonReturn else {
                scheduleDockVisibilitySync()
                return false
            }
        } else if forUpdate, existingTransfer?.hasPendingTransfers == true {
            AppLog.info("Updater", "应用更新重启优先于局域网快传，跳过未完成传输拦截")
        }
        let ready = relay?.prepareForExit() != false
        if !ready { scheduleDockVisibilitySync() }
        return ready
    }

    func resolveTermination(
        updater: AppUpdater,
        launchInstaller: @escaping (URL) throws -> Void = AppUpdater.launchInstaller,
        replyLater: @escaping (Bool) -> Void
    ) -> NSApplication.TerminateReply {
        if quitPending { return .terminateLater }
        guard confirmReadyToTerminate(forUpdate: updater.hasPendingInstallation) else {
            updater.cancelPendingInstallation()
            return .terminateCancel
        }
        if usedRecorder, recorder.needsAsynchronousShutdown {
            quitPending = true
            recorder.stopForTermination { [weak self] in
                // 即使录制在检查后恰好结束，也要等系统收到延迟退出答复再回调。
                DispatchQueue.main.async {
                    let ready = updater.commitPendingInstallation(launch: launchInstaller)
                    if !ready {
                        self?.quitPending = false
                        self?.recorder.resumeAfterCancelledTermination()
                        self?.showSettings(page: PreferencePage.about.rawValue)
                    }
                    replyLater(ready)
                }
            }
            return .terminateLater
        }
        guard updater.commitPendingInstallation(launch: launchInstaller) else {
            showSettings(page: PreferencePage.about.rawValue)
            return .terminateCancel
        }
        if usedRecorder { recorder.shutdown() }
        return .terminateNow
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        resolveTermination(updater: .shared) { ready in
            sender.reply(toApplicationShouldTerminate: ready)
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        AppLog.info("App", "应用即将退出", metadata: ["relayActive": String(relayActive)], sync: true)
        networkObserver.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
        windows.enabled = false
        mouseScroll.shutdown()
        brightnessController?.stop()
        DisplayColorTable.shared.restoreAll()
        fanControl.shutdownRestoreSystemAuto()
        shortcuts.shutdown(); menu.close(restore:false); clip.shutdown(); capture.shutdown(); relay?.shutdown(); existingTransfer?.shutdown()
        SystemRelay.invalidateCachedAuthorization()
        AppLog.flush()
    }
}

/// 在开启“隐藏程序坞图标”时将最小化转为直接隐藏，保留窗口实例与状态且不在程序坞留驻缩略图。
private final class WorkspaceManagedWindow: NSWindow {
    var shouldHideToMenuBarOnMinimize: (() -> Bool)?
    var onHidToMenuBar: (() -> Void)?

    override func miniaturize(_ sender: Any?) {
        if shouldHideToMenuBarOnMinimize?() == true {
            orderOut(sender)
            onHidToMenuBar?()
            return
        }
        super.miniaturize(sender)
    }
}
