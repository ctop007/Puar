import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

enum RecordingStage {
    case setup, starting, countdown, running, pausing, paused, stopping, draft, saving, saved
}

@MainActor
final class RecordingController: NSObject, ObservableObject {
    var chooseRegion: ((@escaping (NSScreen?, CGRect?) -> Void) -> Void)?
    var cancelRegion: (() -> Void)?
    var onStateChange: (() -> Void)?
    @Published private(set) var stage: RecordingStage = .setup {
        didSet { onStateChange?(); updatePresentation() }
    }
    var isRecording: Bool { [.starting, .countdown, .running, .pausing, .paused, .stopping].contains(stage) }
    var isPaused: Bool { stage == .paused }
    var isBusy: Bool {
        if stage == .saving, let draft = selectedDraft { return backgroundExports[draft.id] == nil }
        return isRecording
    }
    var canDisable: Bool { !hasActiveTerminationWork && panel?.attachedSheet == nil }
    func canLeaveSavePanel() -> Bool {
        guard let sheet = panel?.attachedSheet else { return true }
        panel?.makeKeyAndOrderFront(nil)
        sheet.makeKeyAndOrderFront(nil)
        return false
    }
    @Published var mode = RecordingMode.display {
        didSet {
            guard oldValue != mode, oldValue == .window else { return }
            cancelWindowLookup()
            windows = []
            windowID = nil
            lastWindowFrame = nil
            if stage == .setup { message = nil; permission = nil }
        }
    }
    @Published var systemSound = true
    @Published var microphone = false
    @Published var showClicks = true
    @Published var showCursor = true
    @Published var countdownSeconds = 3
    @Published var defaultSaveFolder: String {
        didSet { preferences.set(defaultSaveFolder, forKey: Self.saveFolderKey) }
    }
    var saveFolderLabel: String {
        defaultSaveFolder.isEmpty ? "每次询问" : (defaultSaveFolder as NSString).abbreviatingWithTildeInPath
    }
    private var saveFolderURL: URL? {
        let path = (defaultSaveFolder as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    @Published private(set) var remaining = 0
    @Published var display: CGDirectDisplayID = CGMainDisplayID() {
        didSet { if oldValue != display { region = nil } }
    }
    @Published var windowID: CGWindowID?
    @Published var windows: [SCWindow] = []
    @Published var region: CGRect?
    @Published var deviceID = ""
    @Published var devices: [AVCaptureDevice] = []
    var selectedMicrophoneMissing: Bool {
        microphone && !deviceID.isEmpty && !devices.contains { $0.uniqueID == deviceID && $0.isConnected }
    }
    @Published var message: String?
    @Published var permission: String?
    @Published var working = false
    @Published var previewing = false
    @Published var seconds = 0.0
    @Published var micPower = 0.0
    @Published var systemPower = 0.0
    @Published var waveform: [Double] = Array(repeating: 0, count: 64)
    @Published var result: RecordingResult?
    @Published var pending: [RecordingDraft] = []
    @Published var selectedDraft: RecordingDraft?
    private var interruptionNotice: String?
    private var panel: CapturePanel?
    private let guide = RecordingGuide()
    private var presentingSession = false
    private var controlsHidden = false
    private var pickerID: UUID?
    private var onCancelSetup: (() -> Void)?
    private var lastWindowFrame: CGRect?
    private let root: URL
    private let fallbackSaveFolder: URL?
    private var autoSaveOnStop = false
    private static let saveFolderKey = "recording.saveFolder"
    private let preferences: UserDefaults
    private let availableBytes: (URL) throws -> Int64?
    private var sink: RecordingSink?
    private var input: RecordingInput?
    private var previewInput: RecordingInput?
    private var previewStopping: Task<Void, Never>?
    private var previewStopID: UUID?
    private var previewTask: Task<Void, Never>?
    private var windowLoadTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var idleReleaseTask: Task<Void, Never>?
    private var backgroundExports: [UUID: Task<Void, Never>] = [:]
    private var latestSavedStart: ContinuousClock.Instant?
    private var stopTask: Task<Void, Never>?
    private var pauseTask: Task<Void, Never>?
    private var isTerminating = false
    private var scope: RecordingScope?
    private var time = RecordingClock()
    private var timer: Timer?
    private var activeID: UUID?
    private var previewID: UUID?
    private var lastDiskCheck = 0.0
    private var systemObserver: [NSObjectProtocol] = []

    init(root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Shoubian/Recordings", isDirectory: true),
         downloads: URL? = nil,
         preferences: UserDefaults = .standard,
         availableBytes: @escaping (URL) throws -> Int64? = {
             try $0.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
         }) {
        self.availableBytes = availableBytes
        self.root = root
        self.fallbackSaveFolder = downloads ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        self.preferences = preferences
        defaultSaveFolder = preferences.string(forKey: Self.saveFolderKey) ?? downloads?.path ?? ""
        super.init()
        guide.onCancel = { [weak self] in self?.hide() }
        guide.onAdjust = { [weak self] screen, rect in
            guard let self, self.stage == .setup else { return }
            self.region = RecordingScope.localRegion(rect, screen: screen.frame)
            self.updatePresentation()
        }
    }

    func chooseDefaultSaveFolder() {
        let owner = NSApp.keyWindow
        guard owner?.attachedSheet == nil else { return }
        let chooser = NSOpenPanel()
        chooser.title = "选择录制保存文件夹"
        chooser.prompt = "选择文件夹"
        chooser.canChooseFiles = false
        chooser.canChooseDirectories = true
        chooser.allowsMultipleSelection = false
        chooser.canCreateDirectories = true
        if let folder = saveFolderURL { chooser.directoryURL = folder }
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = chooser.url else { return }
            self?.defaultSaveFolder = url.path
        }
        if let owner { chooser.beginSheetModal(for: owner, completionHandler: finish) }
        else { chooser.begin(completionHandler: finish) }
    }

    func clearDefaultSaveFolder() { defaultSaveFolder = "" }

    func refreshPendingDrafts() {
        guard !isBusy else { return }
        pending = RecordingDraft.recover(in: root).filter { backgroundExports[$0.id] == nil }
    }

    func configureRecording(audio: Bool, selection: (NSScreen, CGRect)? = nil, onCancel: (() -> Void)? = nil) {
        guard !isBusy, panel?.attachedSheet == nil else { show(); return }
        cancelIdleRelease()
        pickerID = nil
        cancelRegion?()
        dismissPresentation()
        newSetup()
        onCancelSetup = onCancel
        mode = audio ? .audio : .region
        region = nil
        let source = audio ? "record.audio." : "record.video."
        systemSound = preferences.object(forKey: source + "systemSound") as? Bool ?? !audio
        microphone = preferences.object(forKey: source + "microphone") as? Bool ?? audio
        deviceID = preferences.string(forKey: source + "device") ?? ""
        showClicks = preferences.object(forKey: "record.showClicks") as? Bool ?? true
        showCursor = preferences.object(forKey: "record.showCursor") as? Bool ?? true
        let seconds = preferences.object(forKey: "record.countdown") as? Int ?? 3
        countdownSeconds = [0, 3, 5, 10].contains(seconds) ? seconds : 3
        if let (screen, rect) = selection {
            acceptSelection(screen, rect)
            start()
        } else if audio {
            // 录音不需要划屏选区，直接弹出紧凑的录音控制面板。
            prepareAudioSession()
        } else {
            selectRegion()
        }
    }

    private func prepareAudioSession() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens.first
        if let screen { display = screenID(screen) }
        mode = .audio
        region = nil
        message = nil
        permission = nil
        refreshMicrophones()
        presentingSession = true
        controlsHidden = false
        updatePresentation()
    }

    private func rememberOptions() {
        let source = mode == .audio ? "record.audio." : "record.video."
        preferences.set(systemSound, forKey: source + "systemSound")
        preferences.set(microphone, forKey: source + "microphone")
        preferences.set(deviceID, forKey: source + "device")
        preferences.set(showClicks, forKey: "record.showClicks")
        preferences.set(showCursor, forKey: "record.showCursor")
        preferences.set(countdownSeconds, forKey: "record.countdown")
    }

    func screenID(_ screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    var selectedScreen: NSScreen? { NSScreen.screens.first { screenID($0) == display } }
    func selectRegion() {
        guard stage == .setup, !working, let chooseRegion else { return }
        cancelPreview()
        dismissPresentation()
        let request = UUID()
        pickerID = request
        chooseRegion { [weak self] screen, rect in
            guard let self, self.pickerID == request, self.stage == .setup, !self.isTerminating else { return }
            self.pickerID = nil
            guard let screen, let rect else { self.cancelSetup(); return }
            self.acceptSelection(screen, rect)
            self.updatePresentation()
        }
    }
    private func acceptSelection(_ screen: NSScreen, _ rect: CGRect) {
        display = screenID(screen)
        if mode != .audio { mode = .region }
        region = RecordingScope.localRegion(rect, screen: screen.frame)
        message = nil
        refreshMicrophones()
        presentingSession = true
        controlsHidden = false
    }
    func refreshMicrophones() {
        devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    func chooseMicrophone(_ id: String?) {
        guard stage == .setup else { return }
        cancelPreview()
        microphone = id != nil
        if let id { deviceID = id }
        if permission != "screen" { permission = nil; message = nil }
    }

    private func cancelWindowLookup() {
        windowLoadTask?.cancel()
        windowLoadTask = nil
        working = false
    }

    func loadWindows() {
        loadWindows(ifPermitted: requestScreen) {
            try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true).windows
        }
    }
    func loadWindows(ifPermitted: () -> Bool, read: @escaping () async throws -> [SCWindow]) {
        guard mode == .window, stage == .setup, !working, !isTerminating else { return }
        message = nil
        permission = nil
        guard ifPermitted() else { return }
        working = true
        windowLoadTask = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.working = false
                    self?.windowLoadTask = nil
                }
            }
            do {
                try Task.checkCancellation()
                let candidates = try await read()
                guard !Task.isCancelled, let self, stage == .setup, mode == .window else { return }
                windows = candidates.filter { $0.owningApplication?.processID != getpid() && $0.windowLayer == 0 && $0.frame.width >= 2 && $0.frame.height >= 2 }
                    .sorted { ($0.owningApplication?.applicationName ?? "") < ($1.owningApplication?.applicationName ?? "") }
                if !windows.contains(where: { $0.windowID == self.windowID }) { windowID = windows.first?.windowID }
                if windows.isEmpty { message = "没有可录制的窗口。" }
            } catch {
                guard !Task.isCancelled, let self, stage == .setup, mode == .window else { return }
                message = error.localizedDescription
            }
        }
    }
    private var target: (screen: NSScreen, rect: CGRect)? {
        if mode == .window, let quartz = lastWindowFrame ?? windows.first(where: { $0.windowID == windowID })?.frame,
           let primary = NSScreen.screens.first {
            let frame = CGRect(x: quartz.minX, y: primary.frame.maxY - quartz.maxY, width: quartz.width, height: quartz.height)
            let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) } ?? selectedScreen ?? primary
            return (screen, frame)
        }
        guard let screen = selectedScreen ?? NSScreen.main else { return nil }
        if mode != .display, let local = region {
            return (screen, CGRect(x: screen.frame.minX + local.minX, y: screen.frame.maxY - local.maxY,
                                   width: local.width, height: local.height))
        }
        return (screen, screen.frame)
    }

    func show() {
        guard stage != .stopping, !isTerminating else { return }
        cancelIdleRelease()
        if !presentingSession, !isRecording, stage != .draft, stage != .saving { configureRecording(audio: false); return }
        presentingSession = true
        controlsHidden = false
        updatePresentation()
    }
    func updatePresentation() {
        guard presentingSession, let target else { return }
        cancelIdleRelease()
        switch stage {
        case .setup:
            if mode == .audio {
                guide.hide()
            } else {
                guide.show(.setup, target: target.rect, screen: target.screen, clicks: false, adjustable: mode == .region)
            }
        case .countdown:
            if mode == .audio {
                guide.hide()
            } else {
                panel?.orderOut(nil)
                guide.show(.countdown(remaining), target: target.rect, screen: target.screen, clicks: false)
                return
            }
        case .running, .paused, .pausing:
            if mode == .audio { guide.hide() }
            else { guide.show(stage == .running ? .running : .paused, target: target.rect, screen: target.screen, clicks: showClicks) }
        case .draft, .saving, .saved: guide.hide()
        case .starting, .stopping:
            guide.hide(); panel?.orderOut(nil); return
        }
        guard !controlsHidden else { return }
        let controls: CapturePanel
        if let panel { controls = panel }
        else {
            let view = RecordingControlsHost(rootView: RecordingView(model: self))
            // 先按内容测量，再创建面板。零尺寸窗口无法触发可靠的后续几何回调。
            view.sizingOptions = [.intrinsicContentSize]
            controls = CapturePanel.overlay(frame: RecordingGuide.controlsFrame(size: view.intrinsicContentSize,
                                                target: target.rect, visible: target.screen.visibleFrame),
                                            content: view, orderFront: false) { [weak self] in self?.hide() }
            controls.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            controls.hasShadow = true
            controls.sharingType = .none
            controls.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            self.panel = controls
        }
        switch stage {
        case .draft: controls.title = "未保存的录制"
        case .saving: controls.title = "正在保存录制"
        case .saved: controls.title = "录制已保存"
        default: controls.title = mode == .audio ? "录音" : "录屏"
        }
        controls.ignoresMouseEvents = false
        if let view = controls.contentView { sizeControls(view.intrinsicContentSize) }
        if stage == .setup || stage == .draft { controls.makeKeyAndOrderFront(nil) }
        else if !controls.isVisible { controls.orderFrontRegardless() }
    }
    func sizeControls(_ size: CGSize) {
        guard presentingSession, let panel, let target, size.width > 1, size.height > 1 else { return }
        let frame = RecordingGuide.controlsFrame(size: CGSize(width: ceil(size.width), height: ceil(size.height)),
                                                target: target.rect, visible: target.screen.visibleFrame)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }
    private func dismissPresentation() {
        presentingSession = false
        guide.hide()
        panel?.orderOut(nil)
    }
    /// 取消尚未执行的延迟空闲释放任务，确保快速重启录制时可复用面板。
    private func cancelIdleRelease() {
        idleReleaseTask?.cancel()
        idleReleaseTask = nil
    }
    /// 延迟释放空闲控制面板与缓存，避免短周期取消重开时销毁面板对象。
    private func scheduleIdleRelease() {
        cancelIdleRelease()
        guard !presentingSession, !isRecording, stage != .draft, stage != .saving, panel?.attachedSheet == nil else { return }
        idleReleaseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.idleReleaseTask = nil
            self.releaseIdleResourcesIfNeeded()
        }
    }
    /// 在非录制且无草稿/保存弹窗的空闲态销毁控制面板并清空设备与窗口缓存，避免长期驻留内存。
    private func releaseIdleResourcesIfNeeded() {
        guard !presentingSession, !isRecording, stage != .draft, stage != .saving, panel?.attachedSheet == nil else { return }
        panel?.contentView = nil
        panel?.escape = nil
        panel?.close()
        panel = nil
        devices.removeAll()
        windows.removeAll()
        MemoryRelief.releaseUnusedHeap()
    }
    private func cancelSetup() {
        pickerID = nil
        cancelRegion?()
        cancelPreview()
        cancelWindowLookup()
        dismissPresentation()
        scheduleIdleRelease()
        let restore = onCancelSetup
        onCancelSetup = nil
        if !isTerminating { restore?() }
    }
    func hide() {
        if stage == .setup { cancelSetup() }
        else if stage == .countdown || stage == .starting { stop() }
        else if stage == .saved { dismissPresentation(); scheduleIdleRelease() }
        else { controlsHidden = true; panel?.orderOut(nil) }
    }
    private func requestScreen() -> Bool {
        if CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() { return true }
        permission = "screen"
        message = "需要屏幕录制权限才能采集画面或系统声音。"
        return false
    }
    private func requestMic() async -> Bool {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { return true }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined,
           await AVCaptureDevice.requestAccess(for: .audio) { return true }
        guard !Task.isCancelled else { return false }
        permission = "mic"
        message = "需要麦克风权限才能采集输入声音。"
        return false
    }
    func permissionsSettings() {
        let anchor = permission == "mic" ? "Privacy_Microphone" : "Privacy_ScreenCapture"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + anchor) { NSWorkspace.shared.open(url) }
    }
    func useAlternative() {
        guard stage == .setup else { return }
        if permission == "screen" {
            mode = .audio
            region = nil
            systemSound = false
            microphone = true
            refreshMicrophones()
        } else if permission == "mic" {
            microphone = false
            if mode == .audio { systemSound = true }
            cancelPreview()
        }
        permission = nil; message = nil
        updatePresentation()
    }
    func preview() {
        if previewing { cancelPreview(); return }
        guard stage == .setup, !working else { return }
        let id = UUID()
        previewID = id
        previewing = true
        message = nil; permission = nil
        let previous = previewStopping
        previewTask = Task { [self] in
            await previous?.value
            guard !Task.isCancelled, await requestMic(), previewID == id, !Task.isCancelled else {
                if previewID == id { previewing = false }; return
            }
            let source = RecordingInput(sink: nil, meter: { [weak self] _, level in
                Task { @MainActor in if self?.previewID == id { self?.micPower = level } }
            }, interrupted: { [weak self] reason in
                Task { @MainActor in if self?.previewID == id { self?.message = reason; self?.cancelPreview() } }
            })
            previewInput = source
            do {
                try await source.start(RecordingScope(mode: .audio, display: display, region: nil, window: nil,
                                                      systemSound: false, microphone: true, deviceID: deviceID.isEmpty ? nil : deviceID))
            } catch { if previewID == id { message = error.localizedDescription; cancelPreview() } }
        }
    }
    private func takePreview() -> Task<Void, Never>? {
        previewID = nil; previewing = false; micPower = 0
        guard let task = previewTask else { return previewStopping }
        let source = previewInput
        previewInput = nil; previewTask = nil
        task.cancel()
        let id = UUID()
        previewStopID = id
        let stopping = Task<Void, Never> { [weak self] in
            await task.value
            await source?.stop()
            guard let self, previewStopID == id else { return }
            previewStopping = nil
            previewStopID = nil
        }
        previewStopping = stopping
        return stopping
    }
    func cancelPreview() { _ = takePreview() }

    func start() {
        guard stage == .setup, !working, !isTerminating else { return }
        let spec = RecordingScope(mode: mode, display: display, region: region, window: windowID, systemSound: systemSound,
                                  microphone: microphone, deviceID: deviceID.isEmpty ? nil : deviceID,
                                  showClicks: showClicks, showCursor: showCursor)
        message = nil; permission = nil
        if mode == .region && region == nil { selectRegion(); return }
        if mode == .window && windowID == nil { loadWindows(); return }
        if mode == .audio && !systemSound && !microphone { message = "请至少选择一个音源。"; return }
        if microphone, !deviceID.isEmpty {
            do { _ = try RecordingInput.selectedMicrophone(deviceID) }
            catch {
                refreshMicrophones()
                message = error.localizedDescription
                updatePresentation()
                return
            }
        }
        if spec.needsScreen && !requestScreen() { updatePresentation(); return }
        let finishPreview = takePreview()
        rememberOptions()
        time = RecordingClock()
        seconds = 0
        stage = .starting
        let id = UUID()
        activeID = id
        startTask = Task {
            await finishPreview?.value
            guard stage == .starting, activeID == id, !Task.isCancelled else { return }
            if spec.microphone, !(await requestMic()) {
                if stage == .starting { activeID = nil; stage = .setup }; return
            }
            guard stage == .starting, !Task.isCancelled, !isTerminating else { return }
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                guard try hasSpace() else { throw RecordingProblem("磁盘空间不足，请释放空间后重试。") }
                if countdownSeconds > 0 {
                    remaining = countdownSeconds
                    stage = .countdown
                    while remaining > 0 {
                        try await Task.sleep(for: .seconds(1))
                        remaining -= 1
                        if remaining > 0 { updatePresentation() }
                    }
                    guard stage == .countdown, !Task.isCancelled, !isTerminating else { return }
                    stage = .starting
                }
                let draft = RecordingDraft(id: id, created: Date(), mode: spec.mode, systemSound: spec.systemSound, microphone: spec.microphone)
                try draft.create(in: root)
                selectedDraft = draft
                sink = RecordingSink(directory: draft.directory(in: root))
                scope = spec
                seconds = 0; waveform = Array(repeating: 0, count: 64)
                try await startInput(id: id, spec: spec)
            } catch { if stage != .stopping { await failedStart(error) } }
        }
    }
    private func startInput(id: UUID, spec: RecordingScope) async throws {
        let source = RecordingInput(sink: sink, meter: { [weak self] feed, level in
            Task { @MainActor in
                guard let self, self.activeID == id, self.stage == .running else { return }
                if feed == .mic { self.micPower = level } else { self.systemPower = level }
            }
        }, interrupted: { [weak self] reason in
            Task { @MainActor in
                guard let self, self.activeID == id, self.stage == .running || self.stage == .starting else { return }
                AppLog.warn("Recording", "录制被系统中断", metadata: ["reason": reason])
                self.message = reason
                self.stop()
            }
        })
        input = source
        try await source.start(spec)
        guard stage == .starting, activeID == id, !isTerminating else { return }
        time.resume(ProcessInfo.processInfo.systemUptime)
        onCancelSetup = nil
        stage = .running
        installTimer()
        let center = NSWorkspace.shared.notificationCenter
        systemObserver.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.message = "设备进入睡眠，已结束采集。"; self?.stop() }
        })
        systemObserver.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let spec = self.scope, spec.needsScreen, spec.mode != .window, self.selectedScreen == nil else { return }
                self.message = "录制显示器已断开。"; self.stop()
            }
        })
    }
    private func failedStart(_ error: Error) async {
        AppLog.error("Recording", "录制启动失败", metadata: ["error": error.localizedDescription])
        await input?.stop(); input = nil
        if stage == .stopping { return }
        message = error.localizedDescription
        interruptionNotice = message
        discardEmptySession()
        stage = selectedDraft == nil ? .setup : .draft
        sink = nil; activeID = nil
    }
    private func discardEmptySession() {
        guard let draft = selectedDraft, draft.isManifestOnly(in: root) else { return }
        do {
            try draft.removeRecordingFiles(in: root, manifestOnly: true)
            selectedDraft = nil
        } catch { message = error.localizedDescription }
    }

    private func hasSpace() throws -> Bool {
        (try availableBytes(root) ?? Int64.max) >= 64 * 1_024 * 1_024
    }
    private func installTimer() {
        timer?.invalidate()
        lastDiskCheck = ProcessInfo.processInfo.systemUptime
        timer = Timer.scheduledTimer(withTimeInterval: 0.13, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }
    private func tick() {
        guard stage == .running else { return }
        let now = ProcessInfo.processInfo.systemUptime
        seconds = time.elapsed(now)
        if mode == .window, presentingSession, let windowID,
           let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]],
           let bounds = list.first?[kCGWindowBounds as String] as? NSDictionary,
           let frame = CGRect(dictionaryRepresentation: bounds), frame != lastWindowFrame {
            lastWindowFrame = frame
            updatePresentation()
        }
        waveform.removeFirst()
        waveform.append(max(micPower, systemPower))
        if now - lastDiskCheck > 3 {
            lastDiskCheck = now
            if (try? hasSpace()) == false { message = "磁盘空间不足。可选择其他磁盘存储已录片段。"; stop() }
        }
    }
    private func releaseLiveState() {
        time.pause(ProcessInfo.processInfo.systemUptime)
        seconds = time.elapsed(ProcessInfo.processInfo.systemUptime)
        timer?.invalidate(); timer = nil
        micPower = 0; systemPower = 0
        for token in systemObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        systemObserver.removeAll()
    }
    func pauseOrResume() {
        if stage == .running {
            stage = .pausing; releaseLiveState()
            let source = input
            input = nil
            pauseTask = Task {
                await source?.stop()
                if stage == .pausing { stage = .paused }
            }
        } else if stage == .paused, let spec = scope, let id = activeID {
            stage = .starting
            startTask = Task {
                do { try await startInput(id: id, spec: spec) }
                catch { await failedStart(error) }
            }
        }
    }
    func stop() {
        stop(autoSave: false)
    }

    /// 结束当前录制；当通过快捷键再次触发时可强制自动保存到默认或下载目录。
    func stop(autoSave: Bool) {
        guard isRecording, stage != .stopping else { return }
        autoSaveOnStop = autoSave
        let start = startTask, pause = pauseTask, restore = onCancelSetup
        if stage == .countdown || stage == .starting { start?.cancel() }
        onCancelSetup = nil
        dismissPresentation()
        stage = .stopping
        remaining = 0
        releaseLiveState()
        if !isTerminating { restore?() }
        stopTask = Task {
            defer { stopTask = nil }
            await start?.value
            await pause?.value
            startTask = nil; pauseTask = nil
            await input?.stop()
            input = nil; sink = nil; scope = nil; activeID = nil
            lastWindowFrame = nil
            discardEmptySession()
            guard let draft = selectedDraft else {
                autoSaveOnStop = false
                stage = .setup
                scheduleIdleRelease()
                return
            }
            interruptionNotice = message
            // 磁盘空间不足时原地保留片段，待空间足够后再导出。
            if (try? hasSpace()) == false {
                autoSaveOnStop = false
                message = "磁盘空间不足，录制片段已保留。请选择其他磁盘保存。"
                stage = .draft
                refreshPendingDrafts()
                if !isTerminating { show() }
                return
            }
            finishRecording(draft)
        }
    }

    private func finishRecording(_ draft: RecordingDraft) {
        let shouldAutoSave = autoSaveOnStop
        autoSaveOnStop = false
        let targetFolder: URL?
        if !defaultSaveFolder.isEmpty {
            targetFolder = saveFolderURL
        } else if shouldAutoSave {
            targetFolder = fallbackSaveFolder
        } else {
            targetFolder = nil
        }
        guard let folder = targetFolder else { askWhereToSave(); return }
        var isDirectory: ObjCBool = false
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue, files.isWritableFile(atPath: folder.path) else {
            message = "默认保存文件夹不可用，请另选位置。录制片段已保留。"
            askWhereToSave()
            return
        }
        export(draft, to: folder.appendingPathComponent(draft.filename), automatically: true)
    }

    private func askWhereToSave() {
        stage = .draft
        refreshPendingDrafts()
        guard !isTerminating else { return }
        show()
        save()
    }

    func showDraft(_ draft: RecordingDraft) {
        guard backgroundExports[draft.id] == nil else { return }
        guard !isBusy, panel?.attachedSheet == nil else { show(); return }
        cancelSetup()
        controlsHidden = false
        openDraft(draft)
        show()
    }

    func openDraft(_ draft: RecordingDraft) {
        guard !isBusy, backgroundExports[draft.id] == nil, !isTerminating else { return }
        cancelIdleRelease()
        cancelWindowLookup()
        cancelPreview()
        if selectedDraft?.id != draft.id { message = nil; interruptionNotice = nil }
        selectedDraft = draft
        stage = .draft
    }
    func save() {
        guard let draft = selectedDraft, stage == .draft, let panel, panel.attachedSheet == nil else { return }
        let chooser = NSSavePanel()
        chooser.title = draft.mode == .audio ? "存储录音" : "存储录屏"
        chooser.allowedContentTypes = [draft.mode == .audio ? .mpeg4Audio : .mpeg4Movie]
        chooser.canCreateDirectories = true
        chooser.nameFieldStringValue = draft.filename
        if let message { chooser.message = message }
        chooser.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .OK, let url = chooser.url, self.stage == .draft, self.selectedDraft?.id == draft.id else { return }
            self.saveDraft(to: url)
        }
    }

    func saveDraft(to url: URL) {
        guard let draft = selectedDraft, stage == .draft, !isTerminating else { return }
        export(draft, to: url)
    }

    private func exportDestination(_ url: URL, for draft: RecordingDraft, automatically: Bool) throws -> URL {
        let folder = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let destination = folder.appendingPathComponent(url.lastPathComponent)
        let folders: Set<URL> = automatically ? [folder] : [folder, destination.resolvingSymlinksInPath().deletingLastPathComponent()]
        let storage = root.standardizedFileURL.resolvingSymlinksInPath()
        let files = FileManager.default
        // 任一草稿的目录都可能在导出后清理，成片不能放在其中。
        for target in folders {
            var location = FileManager.URLRelationship.other
            try files.getRelationship(&location, ofDirectoryAt: storage, toItemAt: target)
            guard location == .contains, let name = target.pathComponents.dropFirst(storage.pathComponents.count).first,
                  let id = UUID(uuidString: name) else { continue }
            let manifest = storage.appendingPathComponent(name).appendingPathComponent("session.json")
            if id == draft.id || files.fileExists(atPath: manifest.path) {
                throw RecordingProblem("请选择临时录制文件夹以外的位置。")
            }
        }
        return destination
    }

    private func export(_ draft: RecordingDraft, to url: URL, automatically: Bool = false) {
        let interruption = interruptionNotice
        let started = ContinuousClock.now
        message = nil
        let task = Task {
            defer {
                backgroundExports.removeValue(forKey: draft.id)
                if !automatically { exportTask = nil }
                refreshPendingDrafts()
            }
            do {
                let destination = try exportDestination(url, for: draft, automatically: automatically)
                let saved = try await RecordingExport.save(draft, root: root, to: destination, uniqueName: automatically)
                var notice = interruption
                if saved.skipped == 0 && saved.missingAudio.isEmpty {
                    do { try draft.removeRecordingFiles(in: root) }
                    catch { notice = [notice, "成片已保存，临时片段未能完全清理。"].compactMap { $0 }.joined(separator: "\n") }
                }
                else {
                    var notices: [String] = []
                    if saved.skipped > 0 { notices.append("\(saved.skipped) 个片段无法读取") }
                    if !saved.missingAudio.isEmpty { notices.append(saved.missingAudio.joined(separator: "、") + "没有可读音轨") }
                    notice = notices.joined(separator: "，") + "。已保存其余内容，原始片段已保留。"
                }
                // 较早的大文件可能更晚导出，不应替换刚刚完成的新录制及访达入口。
                if latestSavedStart.map({ started > $0 }) ?? true {
                    latestSavedStart = started
                    result = saved
                }
                // 后台导出也更新最近保存，但只有当前录制可以切换浮窗状态。
                guard selectedDraft?.id == draft.id, stage == .saving else { return }
                message = notice
                presentingSession = !isTerminating
                controlsHidden = false
                selectedDraft = nil; stage = .saved
            } catch {
                guard selectedDraft?.id == draft.id, stage == .saving else { return }
                message = "保存失败，录制片段已保留。\n" + error.localizedDescription
                if automatically { askWhereToSave() }
                else {
                    stage = .draft
                    if !isTerminating { show() }
                }
            }
        }
        if automatically { backgroundExports[draft.id] = task }
        else { exportTask = task }
        presentingSession = !isTerminating
        controlsHidden = false
        stage = .saving
    }
    func discard() {
        guard let draft = selectedDraft, let panel, stage == .draft, panel.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "丢弃这次临时录制？"
        alert.informativeText = "已导出的文件会保留。"
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "丢弃").hasDestructiveAction = true
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .alertSecondButtonReturn, self.selectedDraft?.id == draft.id else { return }
            do { try draft.removeRecordingFiles(in: self.root); self.dismissPresentation(); self.newSetup() }
            catch { self.message = error.localizedDescription }
        }
    }
    func newSetup() {
        cancelWindowLookup()
        selectedDraft = nil; interruptionNotice = nil; message = nil; permission = nil
        lastWindowFrame = nil
        refreshPendingDrafts()
        stage = .setup
    }
    /// 是否存在尚未结束的录制或后台导出任务，用于决定退出时是否需要异步等待。
    var hasActiveTerminationWork: Bool {
        isRecording || stopTask != nil || exportTask != nil || !backgroundExports.isEmpty
    }
    var needsAsynchronousShutdown: Bool {
        hasActiveTerminationWork || previewInput != nil || previewTask != nil || previewStopping != nil
    }

    /// 录制已安全收尾，但安装器启动失败。继续允许打开已有草稿与开始下一次录制。
    func resumeAfterCancelledTermination() {
        guard isTerminating else { return }
        isTerminating = false
        refreshPendingDrafts()
    }

    func stopForTermination(_ completion: @escaping () -> Void) {
        isTerminating = true
        cancelIdleRelease()
        cancelWindowLookup()
        onCancelSetup = nil
        pickerID = nil
        cancelRegion?()
        dismissPresentation()
        let preview = takePreview()
        if isRecording { stop() }
        if preview == nil && stopTask == nil && exportTask == nil && backgroundExports.isEmpty {
            panel?.contentView = nil
            panel?.close(); panel = nil
            completion()
            return
        }
        Task {
            await preview?.value
            await stopTask?.value
            await exportTask?.value
            for task in Array(backgroundExports.values) { await task.value }
            panel?.contentView = nil
            panel?.close(); panel = nil
            completion()
        }
    }
    func shutdown() { stopForTermination {}; panel?.orderOut(nil) }
}
