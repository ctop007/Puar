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

@MainActor
enum SelectionReader {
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
        }
        guard CGPreflightPostEventAccess() else { throw SelectionIssue.permission }
        guard app.bundleIdentifier != "com.apple.finder" else { throw SelectionIssue.noText }
        let value = try await copySelection(on: board, source: app.bundleIdentifier, isCurrent: {
            guard app.isActive, !IsSecureEventInputEnabled() else { return false }
            let current = ClipAX.focus(pid: pid)
            if let current, ClipAX.secure(current) { return false }
            guard let focus else { return true }
            return current.map { CFEqual($0, focus) } == true
        }, sendCopy: {
            guard let source = CGEventSource(stateID: .privateState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false) else { return }
            for event in [down, up] {
                event.flags = .maskCommand
                event.setIntegerValueField(.eventSourceUserData, value: copyEventID)
                event.postToPid(pid)
            }
        }, started: copyStarted, finished: copyFinished)
        return try SelectedPassage(value, bounds: bounds)
    }

    private static let copyEventID: Int64 = 0x50554152434F5059

    static func copySelection(on board: NSPasteboard, source: String?, isCurrent: () -> Bool,
                              sendCopy: () -> Void, started: () -> Void, finished: (Int?) -> Void) async throws -> String {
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
        let deadline = ContinuousClock.now + .milliseconds(650)
        while board.changeCount == before, .now < deadline, !interrupted {
            try await Task.sleep(for: .milliseconds(18))
        }
        let copied = board.changeCount
        guard copied != before, !interrupted, isCurrent() else { throw SelectionIssue.noText }
        let reported = board.string(forType: ImagePasteboard.sourceType)
        if let reported, !reported.isEmpty, reported != source { throw SelectionIssue.noText }
        let types = board.types ?? []
        let safe = ClipCapturePolicy.permits(types: types.map(\.rawValue), reportedSource: reported, frontApp: source,
                                              exclusions: [], secureInput: false)
        let text = safe && !types.contains(.fileURL) ? board.string(forType: .string) : nil
        guard board.changeCount == copied else { throw SelectionIssue.noText }
        board.clearContents()
        if !saved.isEmpty, !board.writeObjects(saved) { throw SelectionIssue.clipboardBusy }
        restored = board.changeCount
        guard safe else { throw SelectionIssue.protected }
        guard let text else { throw SelectionIssue.noText }
        return text
    }

    private static func snapshot(_ board: NSPasteboard) -> [NSPasteboardItem]? {
        let types = board.types?.map(\.rawValue) ?? []
        guard ClipCapturePolicy.permits(types: types, reportedSource: nil, frontApp: nil, exclusions: [], secureInput: false),
              !types.contains(where: { $0.localizedCaseInsensitiveContains("promise") }) else { return nil }
        var items = [NSPasteboardItem]()
        var bytes = 0
        for item in board.pasteboardItems ?? [] {
            let saved = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type) else {
                    // AppKit 会为 UTF-8 原文声明这个自动转换类型，即使读取时并无独立数据。
                    if type.rawValue == "public.utf16-external-plain-text", item.types.contains(.string) { continue }
                    return nil
                }
                bytes += data.count
                guard bytes <= 32 * 1024 * 1024, saved.setData(data, forType: type) else { return nil }
            }
            items.append(saved)
        }
        return items
    }
}
