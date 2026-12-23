import AppKit
import Carbon

enum SelectionIssue: Error, Equatable {
    case noText, permission, protected, clipboardBusy, tooLong

    var message: String {
        switch self {
        case .noText: "请先选中一段文字，再按划词翻译快捷键。"
        case .permission: "允许 Puar 使用辅助功能后，就能读取其他应用中选中的文字。"
        case .protected: "此处的文字受保护。"
        case .clipboardBusy: "当前剪贴板无法安全还原。可以复制选区后使用剪贴板翻译。"
        case .tooLong: "选区超过 10,000 字，请分段翻译。"
        }
    }
}

struct SelectedPassage {
    let text: String
    var bounds: CGRect?

    @MainActor init(_ value: String, bounds: CGRect? = nil) throws {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SelectionIssue.noText }
        guard text.count <= TextTranslator.limit else { throw SelectionIssue.tooLong }
        self.text = text
        self.bounds = bounds
    }
}

enum DetectedSelection {
    case passage(SelectedPassage)
    case deferredCopy(bounds: CGRect?)

    var bounds: CGRect? {
        switch self {
        case .passage(let passage): passage.bounds
        case .deferredCopy(let bounds): bounds
        }
    }
}

struct SelectionGestureContext: Equatable {
    let downPoint: CGPoint
    let upPoint: CGPoint
    let clickCount: Int
    let modifiers: NSEvent.ModifierFlags
    let initialWindowFrame: CGRect?

    var midPoint: CGPoint {
        CGPoint(x: (downPoint.x + upPoint.x) * 0.5, y: (downPoint.y + upPoint.y) * 0.5)
    }
}

@MainActor
enum SelectionReader {
    private static var manualAXActivatedAt: [pid_t: ContinuousClock.Instant] = [:]
    private static let manualAXCooldown: Duration = .seconds(15)
    private static let copyEventID: Int64 = 0x50554152434F5059

    private static let floatingIconExcludedBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.screencontinuity",
        "com.apple.screensharing",
        "com.electron.lark.helper"
    ]

    private static let nonTextControlRoles: Set<String> = [
        "AXScrollBar", "AXValueIndicator", "AXSlider", "AXToolbar",
        "AXMenuBar", "AXMenuBarItem", "AXMenu", "AXMenuItem",
        "AXButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton",
        "AXDisclosureTriangle", "AXTabGroup", "AXSplitter", "AXGrowArea",
        "AXColorWell", "AXDockItem"
    ]

    private static let nonTextControlSubroles: Set<String> = [
        kAXCloseButtonSubrole, kAXMinimizeButtonSubrole, kAXZoomButtonSubrole,
        kAXFullScreenButtonSubrole, kAXSecureTextFieldSubrole
    ]

    private static let copyMenuTitles: Set<String> = [
        "Copy", "复制", "拷贝", "拷貝", "複製", "复制(C)", "拷贝(C)", "コピー", "복사"
    ]

    private static let snapshotBlockedTypes: Set<String> = ClipCapturePolicy.sensitiveTypes.subtracting([
        "com.apple.is-remote-clipboard",
        "org.nspasteboard.transienttype"
    ])

    /// 主动为外部应用开启手动辅助功能标志，促使 Electron / Chromium 提前异步构建 AX 树。
    static func prepareAccessibility(for app: NSRunningApplication?) {
        guard let app, app != .current, app.bundleIdentifier != "com.apple.finder",
              !ClipCapturePolicy.passwordManagers.contains(app.bundleIdentifier?.lowercased() ?? ""),
              !IsSecureEventInputEnabled(),
              AXIsProcessTrusted() else {
            return
        }
        let pid = app.processIdentifier
        let now = ContinuousClock.now
        if let last = manualAXActivatedAt[pid], now - last < manualAXCooldown {
            return
        }
        if manualAXActivatedAt.count >= 64 {
            manualAXActivatedAt = manualAXActivatedAt.filter { now - $0.value < manualAXCooldown }
        }
        manualAXActivatedAt[pid] = now
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.05)
        AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    /// 读取目标进程当前焦点窗口或最上层普通窗口的屏幕矩形，用于拦截拖窗或缩放误触。
    static func frontWindowFrame(pid: pid_t) -> CGRect? {
        if AXIsProcessTrusted() {
            let axApp = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(axApp, 0.05)
            for key in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
                guard let value = ClipAX.attribute(axApp, key),
                      CFGetTypeID(value) == AXUIElementGetTypeID() else { continue }
                let window = value as! AXUIElement
                AXUIElementSetMessagingTimeout(window, 0.05)
                var origin = CGPoint.zero
                var size = CGSize.zero
                if let posValue = ClipAX.attribute(window, kAXPositionAttribute),
                   CFGetTypeID(posValue) == AXValueGetTypeID(),
                   AXValueGetValue(posValue as! AXValue, .cgPoint, &origin),
                   let sizeValue = ClipAX.attribute(window, kAXSizeAttribute),
                   CFGetTypeID(sizeValue) == AXValueGetTypeID(),
                   AXValueGetValue(sizeValue as! AXValue, .cgSize, &size),
                   size.width >= 40, size.height >= 40 {
                    return CGRect(origin: origin, size: size)
                }
            }
        }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let dict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  rect.width >= 40, rect.height >= 40 else {
                continue
            }
            return rect
        }
        return nil
    }

    static func didWindowFrameChange(from initial: CGRect?, to current: CGRect?) -> Bool {
        guard let initial, let current else { return false }
        return abs(initial.minX - current.minX) >= 1
            || abs(initial.minY - current.minY) >= 1
            || abs(initial.width - current.width) >= 1
            || abs(initial.height - current.height) >= 1
    }

    static func isNonTextInteractiveControl(role: String?, subrole: String?) -> Bool {
        if let subrole, nonTextControlSubroles.contains(subrole) {
            return true
        }
        if let role, nonTextControlRoles.contains(role) {
            return true
        }
        return false
    }

    static func isEmptySelectionLineCopy(types: [NSPasteboard.PasteboardType], vscodeMetadata: String?) -> Bool {
        let rawTypes = Set(types.map(\.rawValue))
        if rawTypes.contains("com.sublimetext.fullLine")
            || rawTypes.contains("application/x-jetbrains-editor-empty-selection") {
            return true
        }
        if let metadata = vscodeMetadata,
           metadata.contains("\"isFromEmptySelection\":true")
           || metadata.contains("\"isFromEmptySelection\": true") {
            return true
        }
        return false
    }

    /// 仅通过辅助功能只读检测当前前台应用的选区，绝不触碰剪贴板或发送模拟按键。
    static func passiveSelection(in app: NSRunningApplication, points: [CGPoint] = []) -> DetectedSelection? {
        guard app.isActive, app != .current, app.bundleIdentifier != "com.apple.finder" else { return nil }
        guard !IsSecureEventInputEnabled(),
              !ClipCapturePolicy.passwordManagers.contains(app.bundleIdentifier?.lowercased() ?? "") else {
            return nil
        }
        guard AXIsProcessTrusted() else { return nil }
        prepareAccessibility(for: app)
        return readPassiveCandidates(pid: app.processIdentifier, points: points)
    }

    /// 划词浮标专用检测：优先深度只读 AX（含 TextMarkerRange），未命中时经防误触守卫与菜单栏状态校验后执行静默快照还原。
    static func detectForFloatingIcon(
        in app: NSRunningApplication,
        gesture: SelectionGestureContext,
        board: NSPasteboard,
        copyStarted: () -> Void,
        copyFinished: (Int?) -> Void
    ) async -> DetectedSelection? {
        if let passive = passiveSelection(in: app, points: [gesture.upPoint, gesture.midPoint]) {
            if case .passage = passive { return passive }
        }
        guard app.isActive, app != .current, !IsSecureEventInputEnabled(), AXIsProcessTrusted() else {
            return nil
        }
        let bundleID = app.bundleIdentifier?.lowercased() ?? ""
        guard !floatingIconExcludedBundleIDs.contains(bundleID),
              !ClipCapturePolicy.passwordManagers.contains(bundleID) else {
            return nil
        }
        let pid = app.processIdentifier
        if let focus = ClipAX.focus(pid: pid) {
            if ClipAX.secure(focus) { return nil }
            if ClipAX.editable(focus), ClipAX.selection(focus)?.length == 0 {
                return nil
            }
        }
        if didWindowFrameChange(from: gesture.initialWindowFrame, to: frontWindowFrame(pid: pid)) {
            return nil
        }
        if hitsNonTextElement(pid: pid, points: [gesture.downPoint, gesture.upPoint]) {
            return nil
        }

        let copyMenu = lookupCopyMenuItem(pid: pid)
        switch copyMenu {
        case .disabled:
            return nil
        case .enabled(let menuItem):
            let canFallbackKey = CGPreflightPostEventAccess() && !gesture.modifiers.contains(.shift)
            let copied = try? await copySelection(
                on: board,
                source: app.bundleIdentifier,
                timeout: .milliseconds(140),
                isCurrent: { isProbeStillValid(app: app, pid: pid) },
                sendCopy: {
                    let result = AXUIElementPerformAction(menuItem, kAXPressAction as CFString)
                    if result != .success && canFallbackKey {
                        postCopyShortcut(to: pid)
                    }
                },
                started: copyStarted,
                finished: copyFinished
            )
            guard let copied, let passage = try? SelectedPassage(copied) else { return nil }
            return .passage(passage)
        case .notFound:
            guard CGPreflightPostEventAccess(), !gesture.modifiers.contains(.shift) else { return nil }
            let copied = try? await copySelection(
                on: board,
                source: app.bundleIdentifier,
                timeout: .milliseconds(160),
                isCurrent: { isProbeStillValid(app: app, pid: pid) },
                sendCopy: { postCopyShortcut(to: pid) },
                started: copyStarted,
                finished: copyFinished
            )
            guard let copied, let passage = try? SelectedPassage(copied) else { return nil }
            return .passage(passage)
        }
    }

    private static func isProbeStillValid(app: NSRunningApplication, pid: pid_t) -> Bool {
        guard app.isActive, !IsSecureEventInputEnabled() else { return false }
        if let current = ClipAX.focus(pid: pid), ClipAX.secure(current) { return false }
        return true
    }

    private static func hitsNonTextElement(pid: pid_t, points: [CGPoint]) -> Bool {
        let screens = ClipScreen.connected
        for point in points {
            guard let quartz = ClipScreen.quartzPoint(for: point, screens: screens),
                  let hit = ClipAX.element(at: quartz, pid: pid) else { continue }
            var current: AXUIElement? = hit
            var depth = 0
            while let element = current, depth <= 2 {
                let role = ClipAX.attribute(element, kAXRoleAttribute) as? String
                let subrole = ClipAX.attribute(element, kAXSubroleAttribute) as? String
                if isNonTextInteractiveControl(role: role, subrole: subrole) {
                    return true
                }
                if depth == 0 && role == "AXImage" {
                    return true
                }
                current = ClipAX.parent(of: element)
                depth += 1
            }
        }
        return false
    }

    private static func readPassiveCandidates(pid: pid_t, points: [CGPoint]) -> DetectedSelection? {
        var candidates: [AXUIElement] = []
        func appendUnique(_ element: AXUIElement) {
            if !candidates.contains(where: { CFEqual($0, element) }) {
                candidates.append(element)
            }
        }
        func appendChain(from start: AXUIElement, maxParents: Int) {
            var current: AXUIElement? = start
            var depth = 0
            while let element = current, depth <= maxParents {
                appendUnique(element)
                current = ClipAX.parent(of: element)
                depth += 1
            }
        }

        if let focus = ClipAX.focus(pid: pid) {
            appendChain(from: focus, maxParents: 4)
        }
        let screens = ClipScreen.connected
        for point in points {
            guard let quartz = ClipScreen.quartzPoint(for: point, screens: screens),
                  let hit = ClipAX.element(at: quartz, pid: pid) else { continue }
            appendChain(from: hit, maxParents: 6)
        }

        var deferredBounds: CGRect?
        var hasDeferred = false
        for element in candidates {
            if ClipAX.secure(element) {
                return nil
            }
            let range = ClipAX.selection(element)
            let bounds = range.flatMap { $0.length > 0 ? ClipAX.bounds(element, range: $0) : nil }
            if let value = ClipAX.attribute(element, kAXSelectedTextAttribute) as? String,
               let passage = try? SelectedPassage(value, bounds: bounds) {
                return .passage(passage)
            }
            if var range, range.length > 0 {
                var raw: CFTypeRef?
                if let parameter = AXValueCreate(.cfRange, &range),
                   AXUIElementCopyParameterizedAttributeValue(
                       element,
                       kAXStringForRangeParameterizedAttribute as CFString,
                       parameter,
                       &raw
                   ) == .success,
                   let value = raw as? String,
                   let passage = try? SelectedPassage(value, bounds: bounds) {
                    return .passage(passage)
                }
                if !hasDeferred {
                    hasDeferred = true
                    deferredBounds = bounds
                }
            }
            if let marker = ClipAX.textFromMarkerRange(element),
               let passage = try? SelectedPassage(marker.text, bounds: marker.bounds ?? bounds) {
                return .passage(passage)
            }
        }
        return hasDeferred ? .deferredCopy(bounds: deferredBounds) : nil
    }

    private enum CopyMenuLookup {
        case enabled(AXUIElement)
        case disabled
        case notFound
    }

    private static func lookupCopyMenuItem(pid: pid_t) -> CopyMenuLookup {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.06)
        guard let barValue = ClipAX.attribute(axApp, kAXMenuBarAttribute),
              CFGetTypeID(barValue) == AXUIElementGetTypeID() else {
            return .notFound
        }
        let menuBar = barValue as! AXUIElement
        AXUIElementSetMessagingTimeout(menuBar, 0.06)
        guard let children = ClipAX.attribute(menuBar, kAXChildrenAttribute) as? [AXUIElement],
              !children.isEmpty else {
            return .notFound
        }

        // 按常见“编辑”菜单位置优先探测，减少跨进程 AX 查询次数。
        var visited = Set<Int>()
        var order: [Int] = []
        for index in [3, 2, 4, 1, 5, 0, 6] where index < children.count && visited.insert(index).inserted {
            order.append(index)
        }
        for index in children.indices where visited.insert(index).inserted {
            order.append(index)
        }

        for index in order {
            if let item = findCopyItem(in: children[index], depth: 0) {
                let enabled = (ClipAX.attribute(item, kAXEnabledAttribute) as? NSNumber)?.boolValue ?? false
                return enabled ? .enabled(item) : .disabled
            }
        }
        return .notFound
    }

    private static func findCopyItem(in element: AXUIElement, depth: Int) -> AXUIElement? {
        guard depth <= 4 else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.05)
        let role = ClipAX.attribute(element, kAXRoleAttribute) as? String
        if role == kAXMenuItemRole {
            let identifier = ClipAX.attribute(element, kAXIdentifierAttribute) as? String ?? ""
            if identifier == "copy:" || identifier == "Copy" {
                return element
            }
            let cmdChar = (ClipAX.attribute(element, "AXMenuItemCmdChar") as? String ?? "").uppercased()
            let cmdMods = (ClipAX.attribute(element, "AXMenuItemCmdModifiers") as? NSNumber)?.intValue ?? -1
            let title = (ClipAX.attribute(element, kAXTitleAttribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if cmdChar == "C" && (cmdMods == 0 || cmdMods == -1) && copyMenuTitles.contains(title) {
                return element
            }
        }
        guard let children = ClipAX.attribute(element, kAXChildrenAttribute) as? [AXUIElement] else {
            return nil
        }
        for child in children {
            if let hit = findCopyItem(in: child, depth: depth + 1) {
                return hit
            }
        }
        return nil
    }

    private static func postCopyShortcut(to pid: pid_t) {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false) else { return }
        for event in [down, up] {
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: copyEventID)
            event.postToPid(pid)
        }
    }

    static func read(in app: NSRunningApplication, board: NSPasteboard,
                     copyStarted: () -> Void, copyFinished: (Int?) -> Void) async throws -> SelectedPassage {
        guard app.isActive else { throw SelectionIssue.noText }
        guard !IsSecureEventInputEnabled(), !ClipCapturePolicy.passwordManagers.contains(app.bundleIdentifier?.lowercased() ?? "") else {
            throw SelectionIssue.protected
        }
        if app == .current, let view = NSApp.keyWindow?.firstResponder as? NSTextView {
            if view.isFieldEditor, view.delegate is NSSecureTextField { throw SelectionIssue.protected }
            let range = view.selectedRange()
            guard range.length > 0 else { throw SelectionIssue.noText }
            return try SelectedPassage((view.string as NSString).substring(with: range))
        }
        guard AXIsProcessTrusted() else { throw SelectionIssue.permission }
        prepareAccessibility(for: app)
        let pid = app.processIdentifier
        let focus = ClipAX.focus(pid: pid)
        var bounds: CGRect?
        if let focus {
            guard !ClipAX.secure(focus) else { throw SelectionIssue.protected }
            let range = ClipAX.selection(focus)
            if let range, range.length > 0 { bounds = ClipAX.bounds(focus, range: range) }
            if let value = ClipAX.attribute(focus, kAXSelectedTextAttribute) as? String, !value.isEmpty {
                return try SelectedPassage(value, bounds: bounds)
            }
            if var range {
                // 编辑器有时会在空选区复制整行，不能把那一行当成划词。
                if range.length == 0, ClipAX.editable(focus) { throw SelectionIssue.noText }
                var raw: CFTypeRef?
                if range.length > 0, let parameter = AXValueCreate(.cfRange, &range),
                   AXUIElementCopyParameterizedAttributeValue(focus, kAXStringForRangeParameterizedAttribute as CFString,
                                                              parameter, &raw) == .success, let value = raw as? String {
                    return try SelectedPassage(value, bounds: bounds)
                }
            }
            if let marker = ClipAX.textFromMarkerRange(focus),
               let passage = try? SelectedPassage(marker.text, bounds: marker.bounds ?? bounds) {
                return passage
            }
        }
        guard app.bundleIdentifier != "com.apple.finder" else { throw SelectionIssue.noText }
        let copyMenu = lookupCopyMenuItem(pid: pid)
        let canPostEvent = CGPreflightPostEventAccess()
        let copyAction: () -> Void
        switch copyMenu {
        case .enabled(let menuItem):
            copyAction = {
                let result = AXUIElementPerformAction(menuItem, kAXPressAction as CFString)
                if result != .success && canPostEvent {
                    postCopyShortcut(to: pid)
                }
            }
        case .disabled, .notFound:
            guard canPostEvent else { throw SelectionIssue.permission }
            copyAction = { postCopyShortcut(to: pid) }
        }
        let value = try await copySelection(on: board, source: app.bundleIdentifier, isCurrent: {
            guard app.isActive, !IsSecureEventInputEnabled() else { return false }
            let current = ClipAX.focus(pid: pid)
            if let current, ClipAX.secure(current) { return false }
            guard let focus else { return true }
            return current.map { CFEqual($0, focus) } == true
        }, sendCopy: copyAction, started: copyStarted, finished: copyFinished)
        return try SelectedPassage(value, bounds: bounds)
    }

    static func copySelection(on board: NSPasteboard, source: String?, timeout: Duration = .milliseconds(650),
                              isCurrent: () -> Bool, sendCopy: () -> Void,
                              started: () -> Void, finished: (Int?) -> Void) async throws -> String {
        guard isCurrent() else { throw SelectionIssue.noText }
        let before = board.changeCount
        guard let saved = snapshot(board), board.changeCount == before else { throw SelectionIssue.clipboardBusy }
        var interrupted = false
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) != copyEventID { interrupted = true }
        }
        var restored: Int?
        started()
        defer {
            if let monitor { NSEvent.removeMonitor(monitor) }
            finished(restored)
        }
        guard isCurrent(), board.changeCount == before else { throw SelectionIssue.noText }
        sendCopy()
        let deadline = ContinuousClock.now + timeout
        while board.changeCount == before, .now < deadline, !interrupted {
            if Task.isCancelled {
                interrupted = true
                break
            }
            try? await Task.sleep(for: .milliseconds(15))
            if Task.isCancelled {
                interrupted = true
                break
            }
        }
        let copied = board.changeCount
        guard copied != before else { throw SelectionIssue.noText }
        if Task.isCancelled { interrupted = true }
        let reported = board.string(forType: ImagePasteboard.sourceType)
        // 若其他应用在探测窗口期内抢先写入剪贴板，保留用户的新内容且不覆盖。
        if let reported, !reported.isEmpty, reported != source { throw SelectionIssue.noText }
        let types = board.types ?? []
        let safe = ClipCapturePolicy.permits(types: types.map(\.rawValue), reportedSource: reported, frontApp: source,
                                              exclusions: [], secureInput: false)
        let vscodeMetadata = board.string(forType: NSPasteboard.PasteboardType("vscode-editor-data"))
        let emptyLineCopy = isEmptySelectionLineCopy(types: types, vscodeMetadata: vscodeMetadata)
        let text = safe && !emptyLineCopy && !types.contains(.fileURL) ? board.string(forType: .string) : nil
        guard board.changeCount == copied else { throw SelectionIssue.noText }
        board.clearContents()
        if !saved.isEmpty, !board.writeObjects(saved) { throw SelectionIssue.clipboardBusy }
        restored = board.changeCount
        if interrupted || !isCurrent() { throw SelectionIssue.noText }
        guard safe else { throw SelectionIssue.protected }
        if emptyLineCopy { throw SelectionIssue.noText }
        guard let text else { throw SelectionIssue.noText }
        return text
    }

    private static func snapshot(_ board: NSPasteboard) -> [NSPasteboardItem]? {
        let types = board.types?.map(\.rawValue) ?? []
        guard !types.contains(where: { snapshotBlockedTypes.contains($0.lowercased()) }),
              !types.contains(where: { $0.localizedCaseInsensitiveContains("promise") }) else { return nil }
        var items = [NSPasteboardItem]()
        var bytes = 0
        for item in board.pasteboardItems ?? [] {
            let saved = NSPasteboardItem()
            var savedAny = false
            for type in item.types {
                guard let data = item.data(forType: type) else {
                    // 跳过无独立底层数据的辅助桥接类型，避免常规应用剪贴板导致快照整体失败。
                    continue
                }
                bytes += data.count
                guard bytes <= 32 * 1024 * 1024, saved.setData(data, forType: type) else { return nil }
                savedAny = true
            }
            if !item.types.isEmpty && !savedAny { return nil }
            items.append(saved)
        }
        return items
    }
}
