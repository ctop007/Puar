import AppKit
import ApplicationServices
import Carbon
import Combine
import SwiftUI

enum ClipPref {
    static let history = "clipboard.history"
    static let paused = "clipboard.paused"
    static let paste = "clipboard.directPaste"
    static let moveToTop = "clipboard.moveToTop"
    static let days = "clipboard.days"
    static let limit = "clipboard.limit"
    static let presentation = "clipboard.presentation"
    static let edge = "clipboard.edge"
    static let caretVisibleCount = "clipboard.caretVisibleCount"
    static let caretVisibleCountOptions = [8, 10, 12, 15, 20, 25, 30]
    static let defaultCaretVisibleCount = 15
    static let caretWidth = "clipboard.caretWidth"
    static let defaultCaretWidth: CGFloat = 382
    static let minCaretWidth: CGFloat = 320
    static let maxCaretWidth: CGFloat = 640
    static let caretMaxHeight = "clipboard.caretMaxHeight"
    static let defaultCaretMaxHeight: CGFloat = 900
    static let minCaretMaxHeight: CGFloat = 320
    static let maxCaretMaxHeight: CGFloat = 1000
    static let snippetFilterStyle = "clipboard.snippetFilterStyle"
    static let excluded = "clipboard.exclusions"
    static func register(_ defaults: UserDefaults) {
        defaults.register(defaults: [history: false, paused: false, paste: false, moveToTop: true,
            days: 7, limit: 200, excluded: "", presentation: ClipPresentation.caret.rawValue,
            edge: ClipPanelEdge.bottom.rawValue, caretVisibleCount: defaultCaretVisibleCount,
            caretWidth: Int(defaultCaretWidth), caretMaxHeight: Int(defaultCaretMaxHeight),
            snippetFilterStyle: ClipSnippetFilterStyle.topTabs.rawValue])
    }
}

@MainActor
final class ClipboardController: NSObject, ObservableObject, NSWindowDelegate {
    typealias Transfer = (String, @escaping () -> Void) -> Void
    var onTranslate: Transfer?
    var onTodo: Transfer?
    /// 将剪贴板图片以悬浮贴图展示到目标屏幕，由 AppDelegate 随“截图与贴图”模块开关注入。
    var onPinImage: ((CGImage, NSScreen?) -> Void)?
    var openPreferences: (() -> Void)?
    var openSnippetLibrary: (() -> Void)?
    @Published var showingSnippetLibrary = false
    /// 工作台剪贴板当前展示的分区（兼容 `showingSnippetLibrary` 双向联动）。
    enum WorkspaceSection: String, Hashable {
        case history, phone, snippets
    }
    @Published var workspaceSection: WorkspaceSection = .history {
        didSet {
            let isSnippets = (workspaceSection == .snippets)
            if showingSnippetLibrary != isSnippets {
                showingSnippetLibrary = isSnippets
            }
        }
    }
    @Published fileprivate(set) var history: [ClipItem] = []
    @Published fileprivate(set) var phoneHistory: [ClipItem] = []
    @Published fileprivate(set) var phoneSyncConfig: ClipboardSyncConfig = CrossDeviceClipboardHub.shared.currentConfig
    @Published private(set) var snippetLibrary = SnippetLibrary()
    var snippets: [ClipItem] { snippetLibrary.items }
    @Published var status = ""
    let phoneHub: CrossDeviceClipboardHub
    private var popup: ClipPopup?
    private var idlePopup: ClipPopup?
    private var settings: NSWindow?
    private var editor: NSWindow?
    private var editorDraft: SnippetEditorDraft?
    private var editorSession: UUID?
    private var invocation: ClipInvocation?
    private var pendingTarget: Task<ClipInvocation, Never>?
    private var generation = UUID()
    private var copyRequest = UUID()
    private let storage: ClipStorageQueue
    private let defaults: UserDefaults
    private let pasteboard: NSPasteboard
    private var timer: Timer?
    private var change = 0
    private var selectionCopyDepth = 0
    private var readingSelection: Bool { selectionCopyDepth > 0 }
    private var idleTicks = 0
    private var suspended = Set<String>()
    private var monitoring = false
    private var stopped = false
    private var featureEnabled = true
    private var lastSweep = Date.distantPast
    private var observations: [AnyCancellable] = []

    init(defaults: UserDefaults = .standard, pasteboard: NSPasteboard = .general, database: URL? = nil,
         phoneHub: CrossDeviceClipboardHub = .shared) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.phoneHub = phoneHub
        storage = ClipStorageQueue(url: database ?? ClipRepository.defaultURL)
        super.init()
        ClipPref.register(defaults)
        $showingSnippetLibrary.dropFirst().sink { [weak self] flag in
            guard let self else { return }
            if flag && self.workspaceSection != .snippets {
                self.workspaceSection = .snippets
            } else if !flag && self.workspaceSection == .snippets {
                self.workspaceSection = .history
            }
        }.store(in: &observations)
        reloadPhoneClipboardState()
        if pasteboard === NSPasteboard.general {
            phoneHub.onPhoneItemsChanged = { [weak self] in
                DispatchQueue.main.async {
                    self?.reloadPhoneClipboardState()
                }
            }
        }
        wireLifecycle()
        reconfigure()
    }

    /// 刷新来自手机端的剪贴板条目与同步策略配置。
    func reloadPhoneClipboardState() {
        phoneSyncConfig = phoneHub.currentConfig
        phoneHistory = phoneHub.phoneHistory.map { $0.asClipItem() }
        popup?.reload()
    }

    func updatePhoneSyncConfig(_ mutateConfig: (inout ClipboardSyncConfig) -> Void) {
        phoneHub.updateConfig(mutateConfig)
        reloadPhoneClipboardState()
        syncMacClipboardSnapshotIfNeeded()
    }

    func removePhoneClipItem(_ item: ClipItem) {
        phoneHub.removePhoneEntry(id: item.id)
        reloadPhoneClipboardState()
    }

    func clearPhoneClipHistory() {
        phoneHub.clearPhoneHistory()
        reloadPhoneClipboardState()
    }

    private func syncMacClipboardSnapshotIfNeeded() {
        guard pasteboard === NSPasteboard.general else { return }
        let currentHistory = history
        let currentLibrary = snippetLibrary
        let hub = phoneHub
        let storage = self.storage
        Task.detached(priority: .utility) {
            var rawImages: [UUID: Data] = [:]
            if hub.currentConfig.enabled && hub.currentConfig.syncImage {
                for item in currentHistory.prefix(hub.currentConfig.maxHistoryCount) where item.isImage {
                    if let png = try? await storage.imageData(for: item.id) {
                        rawImages[item.id] = png
                    }
                }
            }
            hub.updateMacSnapshot(history: currentHistory, imageLoader: { rawImages[$0] }, snippetLibrary: currentLibrary)
        }
    }

    var presentation: ClipPresentation {
        ClipPresentation(rawValue: defaults.string(forKey: ClipPref.presentation) ?? "") ?? .caret
    }
    var edge: ClipPanelEdge {
        ClipPanelEdge(rawValue: defaults.string(forKey: ClipPref.edge) ?? "") ?? .bottom
    }

    func setPresentation(_ style: ClipPresentation, edge newEdge: ClipPanelEdge? = nil) {
        objectWillChange.send()
        defaults.set(style.rawValue, forKey: ClipPref.presentation)
        if let newEdge { defaults.set(newEdge.rawValue, forKey: ClipPref.edge) }
        popup?.applyPresentation()
    }

    var historyEnabled: Bool { defaults.bool(forKey: ClipPref.history) }
    var paused: Bool { defaults.bool(forKey: ClipPref.paused) }
    var directPaste: Bool { defaults.bool(forKey: ClipPref.paste) }
    var moveToTopAfterUse: Bool { defaults.bool(forKey: ClipPref.moveToTop) }
    var caretVisibleCount: Int {
        let stored = defaults.integer(forKey: ClipPref.caretVisibleCount)
        return min(max(stored == 0 ? ClipPref.defaultCaretVisibleCount : stored, 5), 30)
    }
    var caretWidth: CGFloat {
        let stored = defaults.double(forKey: ClipPref.caretWidth)
        let value = stored.isFinite && stored > 0 ? CGFloat(stored) : ClipPref.defaultCaretWidth
        return min(max(value, ClipPref.minCaretWidth), ClipPref.maxCaretWidth)
    }
    var caretMaxHeight: CGFloat {
        let stored = defaults.double(forKey: ClipPref.caretMaxHeight)
        let value = stored.isFinite && stored > 0 ? CGFloat(stored) : ClipPref.defaultCaretMaxHeight
        return min(max(value, ClipPref.minCaretMaxHeight), ClipPref.maxCaretMaxHeight)
    }
    var snippetFilterStyle: ClipSnippetFilterStyle {
        ClipSnippetFilterStyle(rawValue: defaults.string(forKey: ClipPref.snippetFilterStyle) ?? "") ?? .topTabs
    }
    var days: Int { max(1, defaults.integer(forKey: ClipPref.days)) }
    var limit: Int { max(1, defaults.integer(forKey: ClipPref.limit)) }
    var customExclusions: [String] {
        ClipCapturePolicy.customExclusions(in: defaults.string(forKey: ClipPref.excluded) ?? "")
    }

    var hasCustomCaretSize: Bool {
        caretVisibleCount != ClipPref.defaultCaretVisibleCount || caretWidth != ClipPref.defaultCaretWidth
            || caretMaxHeight != ClipPref.defaultCaretMaxHeight
    }

    func resetCaretSize() {
        objectWillChange.send()
        for key in [ClipPref.caretVisibleCount, ClipPref.caretWidth, ClipPref.caretMaxHeight] {
            defaults.removeObject(forKey: key)
        }
        popup?.reload()
    }

    func resetInteractionPreferences() {
        objectWillChange.send()
        for key in [ClipPref.history, ClipPref.paste, ClipPref.paused, ClipPref.moveToTop,
                    ClipPref.presentation, ClipPref.edge, ClipPref.caretVisibleCount,
                    ClipPref.caretWidth, ClipPref.caretMaxHeight, ClipPref.snippetFilterStyle] {
            defaults.removeObject(forKey: key)
        }
        reconfigure()
    }

    func setPreference(_ value: Any, key: String) {
        objectWillChange.send()
        defaults.set(value, forKey: key)
        if key == ClipPref.caretVisibleCount || key == ClipPref.caretWidth
            || key == ClipPref.caretMaxHeight || key == ClipPref.snippetFilterStyle {
            popup?.reload()
            return
        }
        if key == ClipPref.moveToTop {
            return
        }
        reconfigure()
        refresh()
    }

    private func observe(_ name: Notification.Name, center: NotificationCenter, _ action: @escaping @MainActor () -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        observations.append(AnyCancellable { center.removeObserver(token) })
    }
    private func wireLifecycle() {
        let center = NSWorkspace.shared.notificationCenter
        for (name, reason, pause) in [
            (NSWorkspace.willSleepNotification, "sleep", true), (NSWorkspace.didWakeNotification, "sleep", false),
            (NSWorkspace.screensDidSleepNotification, "display", true), (NSWorkspace.screensDidWakeNotification, "display", false),
            (NSWorkspace.sessionDidResignActiveNotification, "session", true), (NSWorkspace.sessionDidBecomeActiveNotification, "session", false)
        ] {
            observe(name, center: center) { [weak self] in self?.suspend(reason, value: pause) }
        }
        for (name, pause) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observe(Notification.Name(name), center: DistributedNotificationCenter.default()) { [weak self] in
                self?.suspend("lock", value: pause)
            }
        }
        observe(NSApplication.didChangeScreenParametersNotification, center: .default) { [weak self] in self?.dismiss(returnFocus: false) }
        observe(NSWorkspace.activeSpaceDidChangeNotification, center: center) { [weak self] in self?.dismiss(returnFocus: false) }
    }

    func suspend(_ reason: String, value: Bool) {
        if value {
            suspended.insert(reason)
            dismiss(returnFocus: false)
        } else {
            // 系统在休眠、息屏与锁屏组合事件中偶发漏发单个配对通知，恢复时一并清理关联阻塞标记。
            switch reason {
            case "sleep", "lock":
                suspended.subtract(["sleep", "display", "lock"])
            case "display":
                suspended.subtract(["display", "sleep"])
            case "session":
                suspended.subtract(["session", "lock"])
            default:
                suspended.remove(reason)
            }
        }
        reconfigure()
    }

    func setFeatureEnabled(_ enabled: Bool) {
        featureEnabled = enabled
        if !enabled { dismiss(returnFocus: false); settings?.orderOut(nil) }
        reconfigure()
    }

    private func reconfigure() {
        let active = !stopped && featureEnabled && historyEnabled && !paused && suspended.isEmpty
        guard active != monitoring else { return }
        timer?.invalidate()
        timer = nil
        monitoring = active
        if active {
            change = pasteboard.changeCount // 只采集启用或唤醒之后新复制的内容。
            idleTicks = 0
            schedule()
        }
    }

    private func schedule() {
        guard monitoring else { return }
        let next = Timer(timeInterval: idleTicks > 25 ? 1.2 : 0.45, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll(); self?.schedule() }
        }
        next.tolerance = 0.08
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    func beginSelectionCopy() {
        if selectionCopyDepth == 0 {
            poll()
        }
        selectionCopyDepth += 1
    }

    func endSelectionCopy(restoredChange: Int?) {
        if let restoredChange { change = restoredChange }
        selectionCopyDepth = max(0, selectionCopyDepth - 1)
    }

    func poll() {
        _ = pollPasteboard()
    }

    @discardableResult
    private func pollPasteboard() -> Bool {
        guard monitoring, !readingSelection else { return false }
        if Date().timeIntervalSince(lastSweep) >= 3600 { sweepExpired() }
        let snapshot = pasteboard.changeCount
        guard snapshot != change else { idleTicks = min(idleTicks + 1, 30); return false }
        change = snapshot
        idleTicks = 0
        let front = NSWorkspace.shared.frontmostApplication
        let types = pasteboard.types?.map(\.rawValue) ?? []
        let declared = ImagePasteboard.sourceType
        let excluded = Set(customExclusions.map { $0.lowercased() })
        let secure = IsSecureEventInputEnabled() || front.flatMap { ClipAX.focus(pid: $0.processIdentifier) }.map(ClipAX.secure) == true
        guard ClipCapturePolicy.permits(types: types, reportedSource: nil, frontApp: front?.bundleIdentifier, exclusions: excluded, secureInput: secure) else { return false }
        let sourceID = types.contains(declared.rawValue) ? pasteboard.string(forType: declared) : nil
        guard ClipCapturePolicy.permits(types: types, reportedSource: sourceID, frontApp: front?.bundleIdentifier, exclusions: excluded, secureInput: false) else { return false }
        let name = sourceID.flatMap { id in NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName } ?? sourceID ?? front?.localizedName ?? ""
        let days = days, limit = limit
        let now = Date()
        if types.contains(NSPasteboard.PasteboardType.string.rawValue), let text = pasteboard.string(forType: .string),
           !text.isEmpty, text.utf8.count <= 65536 {
            guard pasteboard.changeCount == snapshot else { return false }
            mutate { try $0.record(text, source: name, now: now, days: days, limit: limit) }
            return true
        } else if let type = pasteboard.availableType(from: [.png, .tiff, .init("public.jpeg")]),
                  let data = pasteboard.data(forType: type), data.count <= ClipImage.maxInputBytes,
                  pasteboard.changeCount == snapshot {
            mutate { store in
                if let image = ClipImage(data: data) { try store.record(image, source: name, now: now, days: days, limit: limit) }
            }
            return true
        }
        return false
    }

    private func mutate(_ action: @escaping @Sendable (ClipRepository) throws -> Void, then: (@MainActor () -> Void)? = nil) {
        let days = days, limit = limit
        storage.perform { [weak self] store in
            do {
                try action(store)
                try store.prune(days: days, limit: limit, now: Date())
                let history = try store.items(snippets: false)
                let library = try store.snippetLibrary()
                DispatchQueue.main.async {
                    guard let self, !self.stopped else { return }
                    self.history = history
                    self.snippetLibrary = library
                    self.status = ""
                    self.popup?.reload()
                    self.syncMacClipboardSnapshotIfNeeded()
                    then?()
                }
            } catch {
                AppLog.error("Clipboard", "剪贴板存储操作失败", metadata: ["error": error.localizedDescription])
                let message = (error as? ClipStoreError)?.localizedDescription ?? ClipStoreError.database.localizedDescription
                DispatchQueue.main.async {
                    guard let self, !self.stopped else { return }
                    self.status = message
                    self.popup?.reload()
                }
            }
        }
    }

    func refresh() { lastSweep = Date(); mutate { _ in } }

    /// 定时清理过期历史：仅当数据库确有过期记录被移除或本地缓存为空时才重载列表，避免每小时无谓读取全部缩略图。
    private func sweepExpired() {
        lastSweep = Date()
        let days = days, limit = limit
        let hasCachedHistory = !history.isEmpty
        storage.perform { [weak self] store in
            do {
                let removed = try store.prune(days: days, limit: limit, now: Date())
                guard removed > 0 || !hasCachedHistory else { return }
                let history = try store.items(snippets: false)
                let library = try store.snippetLibrary()
                DispatchQueue.main.async {
                    guard let self, !self.stopped else { return }
                    self.history = history
                    self.snippetLibrary = library
                    self.status = ""
                    self.popup?.reload()
                }
            } catch {
                AppLog.error("Clipboard", "定时清理剪贴板过期记录失败", metadata: ["error": error.localizedDescription])
            }
        }
    }

    /// 在存储队列上执行文件操作与常用片段编辑，独立于剪贴板历史保留周期。
    func changeSnippets<T>(_ action: @escaping @Sendable (ClipRepository) throws -> T,
                           completion: (@MainActor (Result<T, Error>) -> Void)? = nil) {
        storage.perform { [weak self] store in
            do {
                let value = try action(store)
                let library = try store.snippetLibrary()
                DispatchQueue.main.async {
                    guard let self, !self.stopped else { return }
                    self.snippetLibrary = library
                    self.status = ""
                    self.popup?.reload()
                    self.syncMacClipboardSnapshotIfNeeded()
                    completion?(.success(value))
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, !self.stopped else { return }
                    if let completion { completion(.failure(error)) }
                    else { self.status = error.localizedDescription; self.popup?.reload() }
                }
            }
        }
    }

    func show() {
        guard featureEnabled else { return }
        if let popup, popup.window.isVisible, popup.ownsKeyWindow, popup.window.isOnActiveSpace { dismiss(returnFocus: true); return }
        let app = NSWorkspace.shared.frontmostApplication
        let pointer = NSEvent.mouseLocation
        let screens = ClipScreen.connected
        guard let anchor = ClipAnchor.resolve(caret: nil, selectionLength: nil, pointer: pointer, screens: screens) else { return }
        let fallback = ClipInvocation(app: app, element: nil, range: nil, anchor: anchor, canTargetPaste: false)
        let request = UUID()
        generation = request
        let present: @MainActor (ClipInvocation) -> Void = { [weak self] trigger in
            guard let self, self.generation == request, self.featureEnabled, !self.stopped,
                  app?.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
            self.show(invocation: trigger)
        }
        guard AXIsProcessTrusted() else { present(fallback); return }
        // 光标几何查询可能很慢，先显示面板。快速确认时仍使用同一次查询的输入框。
        let lookup = Task.detached(priority: .userInitiated) {
            ClipInvocation.capture(app: app, pointer: pointer, screens: screens) ?? fallback
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, self.generation == request else { return }
            present(fallback)
            if self.generation != request { self.pendingTarget = lookup }
        }
        Task { [weak self] in
            let trigger = await lookup.value
            guard let self else { return }
            if self.generation == request {
                present(trigger)
            } else if self.pendingTarget == lookup {
                self.pendingTarget = nil
                if trigger.canTargetPaste {
                    self.invocation = trigger
                    self.popup?.reload()
                }
            }
        }
    }

    func show(invocation trigger: ClipInvocation) {
        generation = UUID()
        popup?.endSession()
        pendingTarget = nil
        invocation = trigger
        // 用户正在前台主动呼出面板，说明屏幕已解锁且处于活跃会话，清理可能残留的挂起标记。
        if !suspended.isEmpty {
            suspended.removeAll()
            reconfigure()
        }
        let panel = popup ?? idlePopup ?? ClipPopup(owner: self)
        idlePopup = nil
        popup = panel
        // 打开面板瞬间立即采集一次剪贴板，避免处于 1.2 秒空闲轮询间隔时刚复制的内容延迟出现。
        if !pollPasteboard() {
            refresh()
        }
        panel.present(at: trigger.anchor)
    }

    var destination: String { invocation?.app?.localizedName ?? "原应用" }
    var canOfferPaste: Bool { directPaste && invocation?.canTargetPaste == true }
    func rows(snippets: Bool, phone: Bool = false, query: String, group: UUID? = nil, quickAccess: Bool = false) -> [ClipItem] {
        let search = ClipSearchQuery(query)
        if phone { return search.results(in: phoneHistory) }
        guard snippets else { return search.results(in: history) }
        let hidden = quickAccess ? Set(snippetLibrary.groups.filter { !$0.enabled }.map(\.id)) : []
        return search.results(in: self.snippets.filter { item in
            (group == nil || item.snippetGroupID == group) &&
                (!quickAccess || (item.snippetEnabled && item.snippetGroupID.map(hidden.contains) != true))
        })
    }

    func dismiss(returnFocus: Bool) {
        let trigger = invocation
        let panel = popup
        panel?.endSession()
        popup = nil
        invocation = nil
        pendingTarget = nil
        generation = UUID()
        idlePopup = nil
        if let panel, featureEnabled, !stopped, suspended.isEmpty {
            idlePopup = panel
            let dismissed = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard self?.generation == dismissed else { return }
                self?.idlePopup?.endSession()
                self?.idlePopup = nil
                ClipThumbnailCache.removeAll()
                MemoryRelief.releaseUnusedHeap()
            }
        }
        if returnFocus { returnTo(trigger) }
    }

    private func returnTo(_ trigger: ClipInvocation?) {
        guard let original = trigger?.app, !original.isTerminated else { return }
        // 面板通常会自动归还焦点，仅在 Puar 仍处于最前方时重新激活原应用。
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
           original.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            _ = original.activate(options: [])
        }
    }

    func accept(_ item: ClipItem, copyOnly: Bool = false) {
        let trigger = invocation
        let wantsPaste = !copyOnly && directPaste && (pendingTarget != nil || trigger?.canTargetPaste == true)
        if let phoneEntry = phoneHub.phoneEntry(id: item.id) {
            copyRequest = UUID()
            if finishWrite(phoneHub.copyPhoneEntryToSystemPasteboard(phoneEntry, pasteboard: pasteboard)) {
                finishAccept(trigger: trigger, wantsPaste: wantsPaste)
            }
            return
        }
        if !item.isImage {
            if copyText(item.text) {
                promoteHistoryItemIfNeeded(item)
                finishAccept(trigger: trigger, wantsPaste: wantsPaste)
            }
            return
        }
        let session = generation
        Task {
            guard generation == session, await copyToClipboard(item), generation == session else { return }
            finishAccept(trigger: trigger, wantsPaste: wantsPaste)
        }
    }

    private func finishAccept(trigger: ClipInvocation?, wantsPaste: Bool) {
        let lookup = pendingTarget
        let copiedChange = change
        dismiss(returnFocus: true)
        guard wantsPaste, let trigger, let app = trigger.app else { return }
        let session = generation
        Task { [weak self] in
            let deadline = ContinuousClock.now + .milliseconds(800)
            let target = await lookup?.value ?? trigger
            guard target.canTargetPaste else { return }
            while ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(40))
                guard let self, !self.stopped, self.featureEnabled, self.generation == session,
                      self.directPaste, self.pasteboard.changeCount == copiedChange, !app.isTerminated else { return }
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                if front == nil || (front == getpid() && front != app.processIdentifier) { continue }
                guard front == app.processIdentifier else { return }
                // 仅等待焦点归还，绝不重复发送粘贴命令。
                let valid = await Task.detached(priority: .userInitiated) { target.validPasteTarget() }.value
                guard valid else { continue }
                guard ContinuousClock.now < deadline, self.generation == session, !self.stopped, self.featureEnabled, self.directPaste,
                      self.pasteboard.changeCount == copiedChange, app.isActive,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                      !IsSecureEventInputEnabled(), let source = CGEventSource(stateID: .privateState),
                      let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return }
                for event in [down, up] {
                    event.flags = .maskCommand
                    event.postToPid(app.processIdentifier)
                }
                return
            }
        }
    }

    func imageData(for item: ClipItem) async throws -> Data {
        if let phoneEntry = phoneHub.phoneEntry(id: item.id) {
            if let mediaId = phoneEntry.mediaId,
               let url = phoneHub.mediaFileURL(for: mediaId),
               let raw = try? Data(contentsOf: url) {
                return raw
            }
            if let thumb = phoneEntry.thumbnailData {
                return thumb
            }
        }
        return try await storage.imageData(for: item.id)
    }

    @discardableResult
    func copyToClipboard(_ item: ClipItem) async -> Bool {
        guard !Task.isCancelled, !stopped else { return false }
        if let phoneEntry = phoneHub.phoneEntry(id: item.id) {
            copyRequest = UUID()
            return finishWrite(phoneHub.copyPhoneEntryToSystemPasteboard(phoneEntry, pasteboard: pasteboard))
        }
        guard item.isImage else {
            let copied = copyText(item.text)
            if copied { promoteHistoryItemIfNeeded(item) }
            return copied
        }
        let request = UUID(), session = generation, counter = pasteboard.changeCount
        copyRequest = request
        let png = try? await imageData(for: item)
        guard !Task.isCancelled, !stopped, request == copyRequest, session == generation,
              pasteboard.changeCount == counter else { return false }
        guard let png, let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return finishWrite(false) }
        let copied = finishWrite(ImagePasteboard.write(image, png: png, to: pasteboard))
        if copied { promoteHistoryItemIfNeeded(item) }
        return copied
    }

    /// 启用“使用后移至最前”时，将刚取用的历史记录立即置顶并同步写入数据库。
    private func promoteHistoryItemIfNeeded(_ item: ClipItem) {
        guard moveToTopAfterUse, let index = history.firstIndex(where: { $0.id == item.id }), index > 0 else { return }
        let now = Date()
        let newest = history.first?.date ?? now
        let promotedDate = max(now, newest.addingTimeInterval(0.001))
        var updated = history
        let existing = updated.remove(at: index)
        let promoted = ClipItem(id: existing.id, text: existing.text, source: existing.source, date: promotedDate,
                                name: existing.name, group: existing.group, thumbnail: existing.thumbnail,
                                snippetEnabled: existing.snippetEnabled, snippetGroupID: existing.snippetGroupID)
        updated.insert(promoted, at: 0)
        history = updated
        let id = existing.id
        mutate { try $0.promoteHistory(id, now: promotedDate) }
    }

    private func copyText(_ text: String) -> Bool {
        copyRequest = UUID()
        pasteboard.clearContents()
        return finishWrite(pasteboard.setString(text, forType: .string))
    }

    private func finishWrite(_ written: Bool) -> Bool {
        guard written else {
            status = "未能写入剪贴板，请重试。"
            popup?.reload()
            return false
        }
        change = pasteboard.changeCount
        return true
    }

    /// 从快捷剪贴板浮窗触发图片贴图：异步加载原图，完成后关闭浮窗并展示桌面贴图。
    func pinFromPopup(_ item: ClipItem) {
        guard item.isImage, onPinImage != nil else { return }
        let session = generation
        let sourceWindow = popup?.window
        Task { [weak self] in
            guard let self, self.generation == session else { return }
            _ = await self.pinImage(item, from: sourceWindow, dismissPopup: true, expectedSession: session)
        }
    }

    /// 将剪贴板中的图片记录（含本地历史与手机剪贴）解码并创建为桌面贴图。
    @discardableResult
    func pinImage(_ item: ClipItem, from sourceWindow: NSWindow? = nil, dismissPopup: Bool = false,
                  expectedSession: UUID? = nil) async -> Bool {
        guard item.isImage, !Task.isCancelled, !stopped, let onPinImage else { return false }
        let targetScreen = sourceWindow?.screen
            ?? popup?.window.screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
        let data = try? await imageData(for: item)
        guard !Task.isCancelled, !stopped,
              expectedSession == nil || generation == expectedSession else { return false }
        guard let data else {
            AppLog.error("Clipboard", "读取剪贴板图片用于贴图失败", metadata: ["id": item.id.uuidString])
            NSSound.beep()
            if dismissPopup, popup?.isVisible == true {
                status = "未能读取图片，请重试。"
                popup?.reload()
            }
            return false
        }
        let decoded = await Task.detached(priority: .userInitiated) {
            PinCollection.decodeImage(data)
        }.value
        guard !Task.isCancelled, !stopped,
              expectedSession == nil || generation == expectedSession else { return false }
        guard let image = decoded else {
            AppLog.error("Clipboard", "解析剪贴板图片用于贴图失败", metadata: ["id": item.id.uuidString])
            NSSound.beep()
            if dismissPopup, popup?.isVisible == true {
                status = "无法解析这张图片。"
                popup?.reload()
            }
            return false
        }
        if dismissPopup {
            dismiss(returnFocus: true)
        }
        onPinImage(image, targetScreen)
        return true
    }

    func transfer(_ item: ClipItem, todo: Bool) {
        guard !item.isImage, let action = todo ? onTodo : onTranslate, let panel = popup, let anchor = invocation?.anchor else { return }
        let session = generation
        panel.hide()
        action(item.text) { [weak self, weak panel] in
            // 窗口发出关闭通知时仍持有焦点，等关闭完成后再将焦点交回面板。
            DispatchQueue.main.async { [weak self, weak panel] in
                guard let self, self.generation == session, let panel else { return }
                panel.present(at: anchor)
            }
        }
    }

    /// 判断是否需要在“加入常用片段”时展开分组选择子菜单。
    var hasSelectableFavoriteGroups: Bool {
        let groups = snippetLibrary.groups
        return groups.count > 1 || (groups.count == 1 && groups[0].name != "常用")
    }

    func favorite(_ item: ClipItem, group: String = "常用") {
        guard !item.isImage else { return }
        let id = UUID()
        let trimmed = group.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetGroup = trimmed.isEmpty ? "常用" : trimmed
        let session = generation
        mutate({ try _ = $0.saveSnippet(id: id, text: item.text, name: "", group: targetGroup) }) { [weak self] in
            guard let self, self.generation == session else { return }
            self.popup?.selectSnippet(id)
        }
    }

    func showSettings() {
        dismiss(returnFocus: false)
        if let openPreferences { openPreferences(); return }
        let window = settings ?? makeWindow("剪贴板设置", size: NSSize(width: 480, height: 475))
        window.contentView = NSHostingView(rootView: ClipSettings(controller: self, hostWindow: { [weak window] in window }))
        settings = window
        refresh()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(_ title: String, size: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.minSize = size
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    func edit(_ item: ClipItem?, group: String = "常用", prefilledText: String? = nil) {
        guard editor == nil else { editor?.makeKeyAndOrderFront(nil); return }
        let window = makeWindow(item == nil ? "新建片段" : "编辑片段", size: NSSize(width: 400, height: 280))
        let draft = SnippetEditorDraft(item: item, group: group, prefilledText: prefilledText)
        window.delegate = self
        editor = window
        editorDraft = draft
        editorSession = generation
        window.contentView = NSHostingView(rootView: ClipEditor(
            controller: self, draft: draft,
            cancel: { [weak window] in window?.performClose(nil) },
            finish: { [weak window] in window?.close() }
        ))
        popup?.hide()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func canQuit() -> Bool {
        guard let draft = editorDraft else { return true }
        guard !draft.saving else { return false }
        guard draft.hasChanges else { return true }
        editor?.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "放弃未保存的片段修改？"
        alert.addButton(withTitle: "继续编辑")
        alert.addButton(withTitle: "放弃修改")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender !== editor || canQuit()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === editor else { return }
        let session = editorSession, savedID = editorDraft?.savedID
        editorDraft = nil
        editorSession = nil
        editor = nil
        // 等系统完成关窗和焦点归还，再恢复本次调用的面板。
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == session, self.editor == nil, !self.stopped,
                  let anchor = self.invocation?.anchor, let panel = self.popup else { return }
            if let savedID { panel.selectSnippet(savedID) }
            panel.present(at: anchor)
        }
    }

    func remove(_ item: ClipItem, from hostWindow: NSWindow? = nil) {
        guard let window = hostWindow ?? popup?.window else { return }
        confirm(title: "删除「\(item.group)」中的「\(item.title)」？", detail: "", button: "删除片段", window: window) { [weak self] in
            self?.changeSnippets { try $0.removeSnippet(item) }
        }
    }

    func removeHistoryItem(_ item: ClipItem) {
        let id = item.id
        mutate { try $0.deleteHistory(id) }
    }

    func confirmRemoveHistoryItem(_ item: ClipItem, from window: NSWindow) {
        confirm(title: "删除这条剪贴记录？", detail: String(item.title.prefix(60)), button: "删除记录", window: window) { [weak self] in
            self?.removeHistoryItem(item)
        }
    }

    func confirmClear(from window: NSWindow) {
        let ids = history.map(\.id)
        confirm(title: "清空 \(ids.count) 条历史记录？", detail: "已保存的片段会保留。", button: "清空历史", window: window) { [weak self] in
            self?.mutate { try $0.clearHistory(recordIDs: ids) }
        }
    }
    func confirmEnable(from window: NSWindow) {
        confirm(title: "启用剪贴板历史？", detail: "文字和图片保存在本机，保留 \(days) 天。可排除指定应用，部分来源可能无法识别。", button: "启用历史", window: window) { [weak self] in
            self?.setPreference(true, key: ClipPref.history)
        }
    }
    private func confirm(title: String, detail: String, button: String, window: NSWindow, apply: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: button)
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = ""
        alert.beginSheetModal(for: window) { result in
            if result == .alertSecondButtonReturn { apply() }
        }
    }
    func shutdown() {
        stopped = true
        reconfigure()
        dismiss(returnFocus: false)
        for window in [editor, settings].compactMap({ $0 }) {
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .abort) }
            window.contentView = nil
            window.close()
        }
        editor = nil
        settings = nil
        observations.removeAll()
        storage.drain()
    }
}
