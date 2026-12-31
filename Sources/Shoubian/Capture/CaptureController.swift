import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum CaptureTextCopy: Equatable {
    case copied(Int), noText, recognitionFailed, pasteboardFailed, clipboardChanged

    var count: Int {
        if case .copied(let count) = self { return count }
        return 0
    }

    var message: String {
        switch self {
        case .copied(let count): "已识别并复制 \(count) 字"
        case .noText: "未识别到文字"
        case .recognitionFailed: "文字识别失败，请重试"
        case .pasteboardFailed: "未能写入剪贴板"
        case .clipboardChanged: "剪贴板已更新，未覆盖"
        }
    }

    static func recognizedText(in image: CGImage) async -> String? {
        try? await CaptureOCR.recognize(image).map(\.text).joined(separator: "\n")
    }

    @MainActor static func write(_ text: String?, to board: NSPasteboard, ifUnchangedSince change: Int? = nil) -> Self {
        guard let text else { return .recognitionFailed }
        guard !text.isEmpty else { return .noText }
        if let change, board.changeCount != change { return .clipboardChanged }
        board.clearContents()
        return board.setString(text, forType: .string) ? .copied(text.count) : .pasteboardFailed
    }
}

@MainActor
private final class TextTranslationWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    let editor: TextTranslator
    let initialText: String
    var hasEditedInput: Bool { !editor.input.isEmpty && editor.input != initialText }
    var confirmDiscard: () -> Bool = { false }
    var onClose: (() -> Void)?
    init(text:String, notice:String, desktop: DesktopTranslation?, closeTitle:String, client: DeepSeekClient.Factory?, settings: @escaping () -> Void) {
        editor = TextTranslator(text:text,notice:notice,client:client)
        if let desktop { editor.loadOriginal(from: desktop) }
        initialText = editor.input
        window = NSWindow(contentRect:CGRect(x:0,y:0,width:525,height:435),
                          styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        super.init()
        window.title = desktop == nil ? "文本翻译" : "截图翻译"
        window.isReleasedWhenClosed = false; window.delegate = self
        window.contentMinSize = NSSize(width: 420, height: 320)
        window.contentView = NSHostingView(rootView:TextTranslationView(editor:editor,model:editor.model,settings:settings,
            closeTitle:closeTitle,close:{ [weak self] in self?.window.performClose(nil) }))
        window.center(); NSApp.activate(ignoringOtherApps:true); window.makeKeyAndOrderFront(nil)
        if desktop == nil && editor.valid { editor.run() }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        !hasEditedInput || confirmDiscard()
    }
    func windowWillClose(_ notification: Notification) { editor.model.stop(); onClose?() }
}

@MainActor
final class CaptureController: NSObject {
    private let translationClient: DeepSeekClient.Factory?
    private let pasteboard: NSPasteboard
    var didCopyImage: (() -> Void)?
    private(set) lazy var selectionTranslation = SelectionTranslation(board: pasteboard, client: translationClient,
        settings: { [weak self] in self?.showLanguages() })
    private(set) lazy var selectionActionButton = SelectionActionButton(
        isBusyCapturing: { [weak self] in self?.panel != nil || self?.task != nil || self?.scrollSession != nil },
        readSelection: { [weak self] app, gesture in
            guard let self else { return nil }
            return await SelectionReader.detectForFloatingIcon(
                in: app,
                gesture: gesture,
                board: self.pasteboard,
                copyStarted: { [weak self] in self?.selectionTranslation.copyStarted() },
                copyFinished: { [weak self] in self?.selectionTranslation.copyFinished($0) }
            )
        },
        onTrigger: { [weak self] app, selection, pointer in
            guard let self else { return }
            switch selection {
            case .passage(let passage):
                self.selectionTranslation.presentPassage(passage, pointer: pointer)
            case .deferredCopy:
                self.selectionTranslation.translate(in: app, anchorPointer: pointer)
            }
        }
    )

    init(translationClient: DeepSeekClient.Factory? = nil, pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.translationClient = translationClient
        pins = PinCollection(pasteboard: pasteboard)
        super.init()
        selectionTranslation.confirmDiscard = { [weak self] in self?.confirmDiscardTranslation() ?? false }
        selectionTranslation.onBeginPresentation = { [weak self] in self?.selectionActionButton.dismiss() }
        pins.didCopy = { [weak self] in self?.didCopyImage?() }
        pins.showTextFeedback = { [weak self] result, rect in self?.showTextFeedback(result, at: rect) }
        pins.didSave = { [weak self] url, rect in
            self?.toast("贴图已保存", at: rect, symbol: "checkmark.circle.fill", savedFile: url)
        }
    }

    enum TransientTool { case capture, ocr, translation, recording, scrollCapture }
    private var transientTool: TransientTool?
    var translationEnabled: () -> Bool = { true }
    var recordingEnabled: () -> Bool = { false }
    var recordSelection: ((NSScreen, CGRect, (() -> Void)?) -> Void)?
    private var scrollSession: ScrollCaptureSession?
    private var epoch = UUID()
    private var task: Task<Void,Never>?
    private var recognition: Task<Void, Never>?
    private var panel: CapturePanel?
    private weak var sleepingPanel: CapturePanel?
    private var displaySelectors: [CapturePanel] = []
    private var translationToolbar: CapturePanel?
    private var desktop: DesktopTranslation?
    private var pickerCompletion: ((NSScreen?, CGRect?) -> Void)?
    private var textWindows = [UUID: TextTranslationWindow]()
    private var workspaceEditor: TextTranslator?
    var workspaceTranslation: TextTranslator {
        if let workspaceEditor { return workspaceEditor }
        let editor = TextTranslator(text: "", notice: "", client: translationClient)
        workspaceEditor = editor
        return editor
    }
    private var languageWindow: NSWindow?
    private var languageClose: NSObjectProtocol?
    let pins: PinCollection
    var openPreferences: (() -> Void)?
    var resumeWorkspaceTranslation: (() -> Void)?
    private var observing = false
    private var awaitingSettings = false
    private var dismissedPermission = false
    private var status: NSPanel?
    private var statusExpiry: Task<Void,Never>?

    private func startObserving() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        center.addObserver(self,selector:#selector(displayChanged),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        center.addObserver(self,selector:#selector(returnedFromSettings),name:NSApplication.didBecomeActiveNotification,object:nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self,selector:#selector(prepareForSleep),name:NSWorkspace.willSleepNotification,object:nil)
        workspace.addObserver(self,selector:#selector(restoreAfterWake),name:NSWorkspace.didWakeNotification,object:nil)
        workspace.addObserver(self,selector:#selector(spaceChanged),name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        workspace.addObserver(self,selector:#selector(otherAppActivated(_:)),name:NSWorkspace.didActivateApplicationNotification,object:nil)
    }
    @objc private func otherAppActivated(_ note: Notification) {
        // 截屏翻译浮层与长截图会话期间用户需要操作底层应用，不应因前台应用切换而自动关闭。
        if transientTool == .translation, desktop != nil { return }
        if transientTool == .scrollCapture, scrollSession != nil { return }
        // 在系统保存面板内编辑文件名时，独立的系统服务可能成为前台进程。
        if let selector = panel?.contentView as? RegionSelector, selector.canvas != nil || selector.saving { return }
        if panel?.attachedSheet != nil { return }
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier, (panel != nil || task != nil) { dismissTransient() }
    }
    @objc func spaceChanged() {
        guard let selector = panel?.contentView as? RegionSelector, selector.needsPreservation else {
            dismissTransient()
            return
        }
        panel?.collectionBehavior.remove(.moveToActiveSpace)
    }

    @objc func prepareForSleep() {
        spaceChanged()
        guard let panel, panel.isVisible, panel.attachedSheet == nil else { return }
        sleepingPanel = panel
        panel.orderOut(nil)
    }

    @objc func restoreAfterWake() {
        guard let sleepingPanel, sleepingPanel === panel else { return }
        self.sleepingPanel = nil
        displayChanged()
        if sleepingPanel === panel { sleepingPanel.makeKeyAndOrderFront(nil) }
    }

    @objc private func displayChanged() {
        pins.screenChanged()
        let original = (panel?.contentView as? RegionSelector)?.originalDisplay
        let unchanged = NSScreen.screens.contains { $0.captureDisplayID == original?.id && $0.frame == original?.frame }
        handleDisplayChange(originalAvailable: unchanged, visibleFrame: (panel?.screen ?? Self.screenAtPointer)?.visibleFrame)
    }

    func handleDisplayChange(originalAvailable: Bool, visibleFrame: CGRect?) {
        guard let selector = panel?.contentView as? RegionSelector, selector.needsPreservation else {
            dismissTransient()
            return
        }
        for other in displaySelectors where other !== panel {
            other.orderOut(nil); other.contentView = nil; other.close()
        }
        displaySelectors.removeAll()
        if !originalAvailable || selector.detachedFromDisplay {
            guard let visibleFrame else { return }
            selector.fitExistingCapture(in: visibleFrame)
        }
    }
    @objc private func returnedFromSettings() {
        if awaitingSettings { awaitingSettings = false; dismissedPermission = !CGPreflightScreenCaptureAccess() }
    }
    @objc private func dismissTransient() {
        sleepingPanel = nil
        transientTool = nil
        epoch = UUID(); task?.cancel(); task = nil
        recognition?.cancel(); recognition = nil
        desktop?.cancel(); desktop = nil
        if let activeScroll = scrollSession {
            scrollSession = nil
            activeScroll.cancel()
        }
        if let toolbar = translationToolbar {
            toolbar.parent?.removeChildWindow(toolbar)
            toolbar.orderOut(nil); toolbar.contentView = nil; toolbar.close()
            translationToolbar = nil
        }
        for selector in displaySelectors where selector !== panel {
            (selector.contentView as? RegionSelector)?.releaseCaptureCallbacks()
            selector.orderOut(nil); selector.contentView = nil; selector.close()
        }
        displaySelectors.removeAll()
        if let current = panel?.contentView as? RegionSelector {
            current.releaseCaptureCallbacks()
        } else if let root = panel?.contentView {
            Self.clearScrollDocuments(in: root)
        }
        panel?.onContentClick = nil
        panel?.orderOut(nil); panel?.contentView = nil; panel?.escape = nil; panel?.close(); panel = nil
        let callback = pickerCompletion; pickerCompletion = nil; callback?(nil,nil)
        MemoryRelief.releaseUnusedHeap()
    }
    private static func clearScrollDocuments(in view: NSView) {
        for subview in view.subviews {
            if let scroll = subview as? NSScrollView {
                scroll.documentView = nil
            } else {
                clearScrollDocuments(in: subview)
            }
        }
    }
    private func permission() -> Bool {
        guard !CGPreflightScreenCaptureAccess() else { dismissedPermission = false; return true }
        if !dismissedPermission, CGRequestScreenCaptureAccess() { return true }
        dismissedPermission = true
        let alert = NSAlert(); alert.messageText = "需要屏幕录制权限"
        alert.informativeText = "Puar 用它截取你选择的画面。请在系统设置中允许 Puar 访问屏幕，然后重新框选。"
        alert.addButton(withTitle:"打开系统设置"); alert.addButton(withTitle:"取消")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            awaitingSettings = true; NSWorkspace.shared.open(url)
        }
        return false
    }
    weak var menuToDismiss: NSMenu?

    func startCapture(onCancel: (() -> Void)? = nil) { select(.capture, onCancel: onCancel) }
    func startRegionOCR(onCancel: (() -> Void)? = nil) { select(.ocr, onCancel: onCancel) }
    func startRegionTranslation(onCancel: (() -> Void)? = nil) { select(.translation, onCancel: onCancel) }
    private func select(_ tool: TransientTool, onCancel: (() -> Void)?) {
        let menu = menuToDismiss
        menuToDismiss = nil
        guard canLeaveEditors() else { onCancel?(); return }
        startObserving(); dismissTransient()
        dismissStatus()
        guard let screen = Self.screenAtPointer, let id = screen.captureDisplayID, permission() else {
            onCancel?()
            return
        }
        if tool == .translation || tool == .ocr { CaptureOCR.prewarmIfNeeded() }
        transientTool = tool
        let session = epoch, frame = screen.frame
        // 菜单可能运行在嵌套事件循环中，主队列要等菜单关闭才继续。
        // 先在后台冻结屏幕，再通过公共运行循环关闭原菜单，保留下拉内容。
        let frozen = menu.map { menu in
            let ids = tool == .capture ? NSScreen.screens.compactMap(\.captureDisplayID) : [id]
            let dismiss: @MainActor @Sendable () -> Void = { [weak menu, weak self] in
                guard self?.epoch == session else { return }
                menu?.cancelTrackingWithoutAnimation()
            }
            return Task.detached {
                let images = await Self.snapshots(ids)
                RunLoop.main.perform(inModes: [.common]) {
                    MainActor.assumeIsolated { dismiss() }
                }
                return images
            }
        }
        task = Task {
            do {
                let images = await frozen?.value
                guard session == epoch, !Task.isCancelled else { return }
                if tool == .capture {
                    try await showDesktopSelectors(primary: screen, session: session, frozen: images, onCancel: onCancel)
                    return
                }
                let image: CGImage
                if let cached = images?[id] { image = cached }
                else { image = try await ScreenSnapshot.take(id) }
                guard epoch == session, !Task.isCancelled,
                      NSScreen.screens.contains(where:{ $0.captureDisplayID == id && $0.frame == frame }) else { return }
                showSelector(on: screen, frame: frame, image: image, tool: tool, onCancel: onCancel)
            } catch {
                guard epoch == session, !Task.isCancelled else { return }
                if !CGPreflightScreenCaptureAccess() { _ = permission() }
                else { message("无法截取当前屏幕，请重新框选。") }
                onCancel?()
            }
        }
    }
    private static var screenAtPointer: NSScreen? { NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main }

    nonisolated private static func snapshots(_ ids: [CGDirectDisplayID]) async -> [CGDirectDisplayID: CGImage] {
        await withTaskGroup(of: (CGDirectDisplayID, CGImage?).self) { group in
            for id in ids {
                group.addTask { (id, try? await ScreenSnapshot.take(id)) }
            }
            var result: [CGDirectDisplayID: CGImage] = [:]
            for await (id, image) in group { result[id] = image }
            return result
        }
    }

    private func showDesktopSelectors(primary: NSScreen, session: UUID, frozen: [CGDirectDisplayID: CGImage]?, onCancel: (() -> Void)?) async throws {
        // 先取得所有显示器的底图，再展示任何一个面板，避免相邻屏幕捕获到选区界面。
        let windows = CaptureWindowFrames.visible()
        let screens = NSScreen.screens
        let ids = screens.compactMap(\.captureDisplayID)
        let images: [CGDirectDisplayID: CGImage]
        if let frozen { images = frozen }
        else { images = await Self.snapshots(ids) }
        guard epoch == session, !Task.isCancelled else { return }
        guard let primaryID = primary.captureDisplayID, images[primaryID] != nil else { throw CocoaError(.fileReadUnknown) }
        let currentScreens = NSScreen.screens
        guard screens.allSatisfy({ original in
            currentScreens.contains { $0.captureDisplayID == original.captureDisplayID && $0.frame == original.frame }
        }) else { return }
        var primaryPanel: CapturePanel?
        for screen in screens {
            guard let id = screen.captureDisplayID, let image = images[id] else { continue }
            let frames = CaptureWindowFrames.local(windows, on: CGDisplayBounds(id))
            let owner = showSelector(on: screen, frame: screen.frame, image: image, tool: .capture,
                                     windowFrames: frames, orderFront: false, onCancel: onCancel)
            displaySelectors.append(owner)
            if id == primaryID { primaryPanel = owner }
        }
        panel = primaryPanel
        for other in displaySelectors where other !== panel { other.orderFrontRegardless() }
        panel?.makeKeyAndOrderFront(nil)
        (panel?.contentView as? RegionSelector)?.followPointer()
    }

    private func focusSelector(_ selector: RegionSelector) {
        guard let owner = selector.window as? CapturePanel, owner !== panel, owner.isVisible,
              displaySelectors.contains(where: { $0 === owner }) else { return }
        panel = owner
        owner.makeKeyAndOrderFront(nil)
    }

    /// 录制区域以 AppKit 全局坐标点返回，选区过程无需读取屏幕像素。
    func chooseRecordingRegion(_ completion: @escaping (NSScreen?, CGRect?) -> Void) {
        guard canLeaveEditors() else { completion(nil, nil); return }
        startObserving(); dismissTransient()
        guard let screen = Self.screenAtPointer else { completion(nil,nil); return }
        pickerCompletion = completion
        showSelector(on: screen, frame: screen.frame, image: nil, tool: .recording)
    }
    func cancelRecordingRegion() {
        if transientTool == .recording { dismissTransient() }
    }
    @discardableResult
    func showSelector(on screen:NSScreen, frame display:CGRect, image:CGImage?, direct:Bool, onCancel: (() -> Void)? = nil) -> CapturePanel {
        showSelector(on: screen, frame: display, image: image,
                     tool: image == nil ? .recording : (direct ? .translation : .capture), onCancel: onCancel)
    }

    @discardableResult
    func showSelector(on screen: NSScreen, frame display: CGRect, image: CGImage?, tool: TransientTool,
                      windowFrames: [CGRect] = [], orderFront: Bool = true, onCancel: (() -> Void)? = nil) -> CapturePanel {
        transientTool = tool
        let size = image.map { CGSize(width:$0.width,height:$0.height) }
        let selector = RegionSelector(frame:CGRect(origin:.zero,size:display.size),
            backdrop:image.map { NSImage(cgImage:$0,size:display.size) },
            scale:size.map { $0.width/display.width } ?? screen.backingScaleFactor, direct: tool != .capture,
            windowFrames: windowFrames)
        selector.originalDisplay = (screen.captureDisplayID, screen.frame)
        if tool == .capture {
            selector.onPointerEntered = { [weak self, weak selector] in
                if let selector { self?.focusSelector(selector) }
            }
            selector.onBeganSelecting = { [weak self, weak selector] in
                guard let self, let selector else { return }
                self.focusSelector(selector)
                for other in self.displaySelectors where other !== selector.window { other.orderOut(nil) }
            }
            selector.onResetSelection = { [weak self, weak selector] in
                guard let self, let selector else { return }
                if selector.detachedFromDisplay || self.displaySelectors.isEmpty && !orderFront {
                    self.select(.capture, onCancel: onCancel)
                    return
                }
                for other in self.displaySelectors where other !== selector.window { other.orderFrontRegardless() }
            }
        }
        if tool == .ocr { selector.setAccessibilityLabel("截图取字，拖动框选后自动识别，按退出键取消") }
        selector.translationEnabled = translationEnabled
        selector.recordingEnabled = recordingEnabled
        selector.colorPasteboard = pasteboard
        selector.onCancel = { [weak self] in
            self?.dismissTransient()
            onCancel?()
        }
        selector.snapshotForSelection = { local in
            guard let image, let size, let crop = image.cropping(to:
                CaptureGeometry.pixelRect(local, displaySize: display.size, imageSize: size)) else { return nil }
            return RegionSnapshot(image: crop, frame: local.offsetBy(dx: display.minX, dy: display.minY))
        }
        selector.onExtractedText = { [weak self, weak selector] text, change in
            guard let self, let selector, self.panel?.contentView === selector else { return }
            let result = CaptureTextCopy.write(text, to: self.pasteboard, ifUnchangedSince: change)
            if case .copied = result {
                self.didCopyImage?()
                let anchor = selector.window?.frame ?? display
                self.dismissTransient(); self.showTextFeedback(result, at: anchor)
            } else { selector.showError(result.message + "，可重新取字。") }
        }
        selector.onCopiedColor = { [weak self, weak selector] in
            guard let self, let selector, self.panel?.contentView === selector else { return }
            self.didCopyImage?()
            self.dismissTransient()
        }
        selector.onSaved = { [weak self, weak selector] url in
            guard let self, let selector, self.panel?.contentView === selector else { return }
            let anchor = selector.window?.frame ?? display
            self.dismissTransient()
            self.toast("截图已保存", at: anchor, symbol: "checkmark.circle.fill", savedFile: url)
        }
        selector.onSelect = { [weak self, weak selector] local, action in
            guard let self, let selector, self.panel?.contentView === selector else { return }
            let global = selector.screenRect(for: local) ?? local.offsetBy(dx:display.minX,dy:display.minY)
            if let callback = self.pickerCompletion {
                self.pickerCompletion = nil; self.dismissTransient(); callback(screen,global); return
            }
            if action == .record {
                guard !selector.detachedFromDisplay, self.recordingEnabled(), let record = self.recordSelection else {
                    selector.showError("当前无法开始录屏"); return
                }
                self.dismissTransient()
                record(screen, global, onCancel)
                return
            }
            if action == .scrollCapture {
                guard !selector.detachedFromDisplay else {
                    selector.showError("原显示器已断开，请重新框选。"); return
                }
                // 对齐到整数逻辑点，确保预热截图与 ScreenCaptureKit 采集流拥有完全一致的像素网格。
                let candidateGlobal = global.integral.intersection(screen.frame)
                let alignedGlobal = (candidateGlobal.width >= 16 && candidateGlobal.height >= 16) ? candidateGlobal : global
                let alignedLocal = alignedGlobal.offsetBy(dx: -display.minX, dy: -display.minY)
                let initial = selector.snapshotForSelection?(alignedLocal)?.image ?? selector.snapshotForSelection?(local)?.image
                self.dismissTransient()
                self.startScrollCapture(on: screen, rect: alignedGlobal, initialImage: initial, onCancel: onCancel)
                return
            }
            guard let crop = selector.finalImage(in: local) else { selector.showError("无法读取该选区，请重新框选。"); return }
            if action == .copy {
                guard Self.copy(crop, to: self.pasteboard) else {
                    selector.showError("未能写入剪贴板，可以再次点击完成。")
                    return
                }
                self.didCopyImage?()
                self.dismissTransient()
                self.toast("已复制截图", at: global)
                return
            }
            self.dismissTransient()
            let snapshot = RegionSnapshot(image: crop, frame: global)
            switch action {
            case .pin: self.pins.add(snapshot)
            case .none where tool == .ocr: self.recognizeRegion(snapshot)
            case .translate,.none:
                guard self.translationEnabled() else { return }
                self.translateRegion(snapshot)
            default: break
            }
        }
        let selectionPanel = CapturePanel.overlay(frame:display,content:selector,orderFront:orderFront) { [weak selector] in selector?.escape() }
        if orderFront { panel = selectionPanel }
        selectionPanel.makeFirstResponder(selector)
        return selectionPanel
    }

    private func startScrollCapture(on screen: NSScreen, rect: CGRect, initialImage: CGImage?, onCancel: (() -> Void)?) {
        startObserving()
        selectionActionButton.dismiss()
        transientTool = .scrollCapture
        let session = ScrollCaptureSession(screen: screen, selection: rect, initialImage: initialImage) { [weak self] outcome in
            guard let self else { return }
            self.scrollSession = nil
            if self.transientTool == .scrollCapture { self.transientTool = nil }
            switch outcome {
            case .cancel:
                onCancel?()
            case .copy(let image):
                if Self.copy(image, to: self.pasteboard) {
                    self.didCopyImage?()
                    self.toast("已复制长截图", at: rect)
                } else {
                    self.toast("未能写入剪贴板", at: rect, symbol: "exclamationmark.triangle")
                }
            case .pin(let image):
                let pinFrame = Self.fittedPinFrame(for: image, near: rect, on: screen)
                self.pins.add(RegionSnapshot(image: image, frame: pinFrame))
            case .save(let image):
                self.saveScrollCapture(image, near: rect)
            }
        }
        scrollSession = session
        session.start()
    }

    private static func fittedPinFrame(for image: CGImage, near rect: CGRect, on screen: NSScreen) -> CGRect {
        let scale = max(1, screen.backingScaleFactor)
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let safe = screen.visibleFrame.insetBy(dx: 24, dy: 24)
        let maxW = max(160, safe.width * 0.8)
        let maxH = max(160, safe.height * 0.8)
        let ratio = min(1, min(maxW / max(1, size.width), maxH / max(1, size.height)))
        size.width = max(60, (size.width * ratio).rounded())
        size.height = max(60, (size.height * ratio).rounded())
        let origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        return CaptureGeometry.inside(CGRect(origin: origin, size: size), safe)
    }

    private func saveScrollCapture(_ image: CGImage, near rect: CGRect) {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        let naming = CaptureSaveName(panel: savePanel)
        NSApp.activate(ignoringOtherApps: true)
        savePanel.begin { [weak self] response in
            guard let self, response == .OK, let url = savePanel.url else { return }
            Task {
                do {
                    let saved = try await CapturePNG.write(image, to: url, automaticStem: naming.automaticStem(for: url))
                    self.toast("长截图已保存", at: rect, symbol: "checkmark.circle.fill", savedFile: saved)
                } catch {
                    let alert = NSAlert(error: error)
                    alert.runModal()
                }
            }
        }
    }

    private func recognizeRegion(_ snapshot: RegionSnapshot) {
        transientTool = .ocr
        let change = pasteboard.changeCount
        recognition = Task { [weak self] in
            let text = await CaptureTextCopy.recognizedText(in: snapshot.image)
            guard !Task.isCancelled, let self else { return }
            let result = CaptureTextCopy.write(text, to: pasteboard, ifUnchangedSince: change)
            recognition = nil
            transientTool = nil
            if case .copied = result { didCopyImage?() }
            if result == .clipboardChanged {
                toast(result.message, at: snapshot.frame, symbol: "text.viewfinder", recognizedText: text)
            } else {
                showTextFeedback(result, at: snapshot.frame)
            }
        }
    }
    private func translateRegion(_ snapshot:RegionSnapshot) {
        let session = DesktopTranslation(image: snapshot.image, client: translationClient)
        session.retry()
        presentTranslation(session, in: snapshot.frame)
    }

    @discardableResult
    func presentTranslation(_ session: DesktopTranslation, in frame: CGRect, orderFront: Bool = true) -> CapturePanel {
        transientTool = .translation
        let close: () -> Void = { [weak self] in self?.dismissTransient() }
        let document = TranslatedDocument(image: session.image)
        let content = NSHostingView(rootView: TranslationOverlay(desktop: session, model: session.translation,
                                                                document: document, close: close))
        content.sizingOptions = []
        desktop = session
        // 窗口服务器将窗口原点取整到点，视图内保留 Retina 显示所需的半点偏移。
        let outer = frame.integral
        let container = NSView(frame: CGRect(origin: .zero, size: outer.size))
        content.frame = frame.offsetBy(dx: -outer.minX, dy: -outer.minY)
        container.addSubview(content)
        let overlay = CapturePanel.overlay(frame:outer,content:container,orderFront:orderFront,escape:close)
        overlay.title = "截图翻译"
        overlay.onContentClick = { [weak self, weak document] point in
            guard let self, let document else { return }
            if let text = document.text(at: document.convert(point, from: nil)), !session.visibleBlocks.isEmpty {
                session.copy(text, to: self.pasteboard)
            } else { close() }
        }
        panel = overlay
        if orderFront {
            let controls = TranslationToolbar(desktop: session, model: session.translation, copyAll: { [weak self] in
                guard let self else { return }
                session.copy(session.visibleBlocks.map(\.text).joined(separator: "\n"), to: self.pasteboard)
            }, edit: { [weak self] in
                // 关闭浮层会清空翻译任务，先把所选服务的译文带入编辑器。
                self?.openText("", notice: "", desktop: session, onReturn: nil)
                self?.dismissTransient()
            }, close: close)
            let bar = NSHostingView(rootView: controls)
            let screen = overlay.screen?.visibleFrame ?? frame
            let barFrame = Self.translationToolbarFrame(size: bar.fittingSize, selection: frame, screen: screen)
            let toolbar = CapturePanel.overlay(frame: barFrame, content: bar, orderFront: false, escape: close)
            toolbar.title = "截图翻译工具栏"
            toolbar.hasShadow = true
            overlay.addChildWindow(toolbar, ordered: .above)
            translationToolbar = toolbar
        }
        return overlay
    }

    static func translationToolbarFrame(size: CGSize, selection: CGRect, screen: CGRect) -> CGRect {
        let safe = screen.insetBy(dx: 4, dy: 4)
        let below = selection.minY - 6 - size.height
        let y = below >= safe.minY || selection.maxY + 6 + size.height > safe.maxY ? below : selection.maxY + 6
        return CaptureGeometry.inside(CGRect(x: selection.maxX - size.width, y: y, width: size.width, height: size.height), safe)
    }
    static func copy(_ image:CGImage, to pb: NSPasteboard = .general) -> Bool {
        ImagePasteboard.write(image, to: pb)
    }
    func showPins() { startObserving(); pins.show() }
    func showLanguages() {
        if let openPreferences { openPreferences(); return }
        if let languageWindow {
            NSApp.activate(ignoringOtherApps: true)
            languageWindow.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 510, height: 246),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "翻译设置"; window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TranslationSettings(close: { [weak window] in window?.close() }))
        languageWindow = window
        languageClose = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let token = self.languageClose { NotificationCenter.default.removeObserver(token) }
                self.languageClose = nil; self.languageWindow = nil
            }
        }
        window.center(); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
    }
    func translateClipboard(_ board: NSPasteboard = .general) {
        let result = TextTranslator.clipboardText(from: board)
        openText(result.text, notice: result.notice, onReturn: nil)
    }
    func translateText(_ text:String, onReturn:@escaping () -> Void) { openText(text,notice:"",onReturn:onReturn) }
    private func openText(_ text:String,notice:String,desktop: DesktopTranslation? = nil,onReturn:(() -> Void)?) {
        let id = UUID()
        let w = TextTranslationWindow(text:text,notice:notice,desktop:desktop,closeTitle:onReturn == nil ? "关闭" : "返回剪贴板",
                                      client: translationClient, settings: { [weak self] in self?.showLanguages() })
        w.confirmDiscard = { [weak self] in self?.confirmDiscardTranslation() ?? false }
        textWindows[id] = w
        w.onClose = { [weak self] in self?.textWindows.removeValue(forKey: id); onReturn?() }
    }
    private func message(_ title:String) {
        let alert = NSAlert(); alert.messageText = title; alert.addButton(withTitle:"好"); alert.runModal()
    }
    private func showTextFeedback(_ result: CaptureTextCopy, at rect: CGRect) {
        toast(result.message, at: rect, symbol: result.count > 0 ? "checkmark" : "text.viewfinder")
    }

    private func dismissStatus() {
        statusExpiry?.cancel(); statusExpiry = nil
        status?.close(); status = nil
    }

    private func toast(_ text: String, at rect: CGRect, symbol: String? = nil, savedFile: URL? = nil,
                       recognizedText: String? = nil) {
        dismissStatus()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
                ?? NSScreen.screens.first(where: { $0.frame.intersects(rect) }) else { return }
        let content = NSHostingView(rootView: Group {
            if savedFile != nil || recognizedText != nil {
                HStack(spacing: 10) {
                    HandworkIcon(symbol ?? "circle-check-big", size: 14.5, weight: .medium).foregroundStyle(HandworkStyle.inkAccent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(text).font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.textPrimary)
                        if let savedFile {
                            Text(verbatim: savedFile.lastPathComponent).font(HandworkStyle.caption)
                                .foregroundStyle(HandworkStyle.textSecondary).lineLimit(1)
                                .truncationMode(.middle).frame(maxWidth: 210, alignment: .leading)
                        }
                    }
                    if let savedFile {
                        Button("在访达中显示") { [weak self] in
                            self?.dismissStatus()
                            NSWorkspace.shared.activateFileViewerSelecting([savedFile])
                        }
                    } else if let recognizedText {
                        Button("复制识别结果") { [weak self] in
                            guard let self else { return }
                            let result = CaptureTextCopy.write(recognizedText, to: self.pasteboard)
                            if case .copied = result { self.didCopyImage?() }
                            self.showTextFeedback(result, at: rect)
                        }
                    }
                }
                .buttonStyle(HandworkSecondaryButtonStyle())
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(HandworkStyle.surface, in: HandworkStyle.shape(HandworkStyle.Radius.card))
                .overlay {
                    HandworkStyle.shape(HandworkStyle.Radius.card).strokeBorder(HandworkStyle.strokeStrong,
                        lineWidth: HandworkStyle.hairline(screen.backingScaleFactor)).allowsHitTesting(false)
                }
            } else if let symbol {
                HandworkLabel(text, icon: symbol, size: 13.5)
                    .font(HandworkStyle.rowTitle).foregroundStyle(HandworkStyle.inkAccent)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(HandworkStyle.softAccent, in: Capsule())
                    .overlay { Capsule().strokeBorder(HandworkStyle.accent.opacity(0.30),
                                                      lineWidth: HandworkStyle.hairline(screen.backingScaleFactor)) }
            } else {
                Text(text).padding(5).frame(width: 108, height: 28).background(.regularMaterial, in: Capsule())
            }
        }.fixedSize())
        let size = content.fittingSize
        let safe = screen.visibleFrame
        let origin = symbol == nil ? CGPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 8)
            : CGPoint(x: safe.midX - size.width / 2, y: safe.maxY - size.height - 32)
        let frame = CaptureGeometry.inside(CGRect(origin: origin, size: size), safe)
        let notice = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        notice.isOpaque = false; notice.backgroundColor = .clear; notice.level = .floating
        notice.ignoresMouseEvents = savedFile == nil && recognizedText == nil
        notice.isReleasedWhenClosed = false; notice.hidesOnDeactivate = false
        notice.title = text; notice.isExcludedFromWindowsMenu = true
        notice.setAccessibilityHelp(savedFile?.lastPathComponent)
        notice.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        notice.contentView = content
        notice.orderFrontRegardless(); status = notice
        if symbol != nil {
            let announcement = [text, savedFile?.lastPathComponent].compactMap { $0 }.joined(separator: "，")
            NSAccessibility.post(element: notice, notification: .announcementRequested,
                                 userInfo: [.announcement: announcement, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        statusExpiry = Task { [weak self, weak notice] in
            let fade = symbol != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let duration = savedFile != nil || recognizedText != nil ? 6500 : (symbol == nil ? 1000 : (fade ? 1400 : 1600))
            do { try await Task.sleep(for: .milliseconds(duration)) }
            catch { return }
            guard let notice, self?.status === notice else { return }
            if fade {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.2
                    notice.animator().alphaValue = 0
                }
            }
            guard self?.status === notice else { return }
            self?.dismissStatus()
        }
    }

    func canLeaveEditors(includingPins: Bool = false) -> Bool {
        guard !includingPins || pins.canClosePins() else { return false }
        guard let selector = panel?.contentView as? RegionSelector else { return true }
        guard !selector.saving, panel?.attachedSheet == nil else {
            panel?.makeKeyAndOrderFront(nil)
            return false
        }
        selector.canvas?.finishText()
        guard selector.canvas?.hasPendingChanges == true else { return true }
        guard confirmDiscardCapture() else {
            panel?.makeKeyAndOrderFront(nil); return false
        }
        return true
    }
    var confirmDiscardCapture: () -> Bool = {
        let alert = NSAlert()
        alert.messageText = "放弃当前截图标注？"
        alert.addButton(withTitle: "继续编辑").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "放弃标注").hasDestructiveAction = true
        alert.window.level = .screenSaver
        return alert.runModal() == .alertSecondButtonReturn
    }
    var confirmDiscardTranslation: () -> Bool = {
        let alert = NSAlert()
        alert.messageText = "放弃已修改的翻译原文？"
        alert.addButton(withTitle: "继续编辑").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "放弃修改").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func canLeaveTranslationDrafts() -> Bool {
        let draft = textWindows.values.first(where: \.hasEditedInput)
        guard draft != nil || workspaceEditor?.input.isEmpty == false || selectionTranslation.hasEditedInput else { return true }
        if confirmDiscardTranslation() { return true }
        if let draft { draft.window.makeKeyAndOrderFront(nil) }
        else if selectionTranslation.hasEditedInput { selectionTranslation.focusDraft() }
        else { resumeWorkspaceTranslation?() }
        return false
    }

    func requestCloseTranslationTools() -> Bool {
        guard canLeaveTranslationDrafts() else { return false }
        closeTranslationTools()
        return true
    }

    func setSelectionIconEnabled(_ enabled: Bool) {
        selectionActionButton.setEnabled(enabled)
    }

    private func closeTranslationTools() {
        selectionActionButton.dismiss()
        selectionTranslation.dismiss()
        if transientTool == .translation { dismissTransient() }
        workspaceEditor?.model.stop()
        workspaceEditor = nil
        for editor in textWindows.values { editor.onClose = nil; editor.window.close() }
        textWindows.removeAll()
        languageWindow?.close()
    }

    func closeCaptureTools() {
        if transientTool == .capture || transientTool == .ocr || transientTool == .scrollCapture { dismissTransient() }
        dismissStatus()
        pins.shutdown()
    }

    func shutdown() {
        selectionActionButton.setEnabled(false)
        dismissTransient()
        closeCaptureTools()
        closeTranslationTools()
        if observing {
            NotificationCenter.default.removeObserver(self); NSWorkspace.shared.notificationCenter.removeObserver(self)
            observing = false
        }
    }
}
