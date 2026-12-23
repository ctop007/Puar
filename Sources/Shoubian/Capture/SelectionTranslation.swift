import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class SelectionPanelState {
    enum Chooser: Equatable { case source, target, voice(String) }
    var pinned = false
    var chooser: Chooser?
}

@MainActor
final class SelectionTranslation {
    private let board: NSPasteboard
    private let client: DeepSeekClient.Factory?
    private let settings: () -> Void
    var confirmDiscard: () -> Bool = { false }
    private var confirming = false
    private var initialInput = ""
    var hasEditedInput: Bool {
        guard let editor else { return false }
        return !editor.input.isEmpty && editor.input != initialInput
    }
    var copyStarted: () -> Void = {}
    var copyFinished: (Int?) -> Void = { _ in }
    var onBeginPresentation: (() -> Void)?
    private var generation = UUID()
    private var pending: Task<Void, Never>?
    private(set) var panel: NSPanel?
    private(set) var editor: TextTranslator?
    let state = SelectionPanelState()
    private let speech = SelectionSpeech()
    private var monitors = [Any]()
    private var spaceObserver: NSObjectProtocol?

    init(board: NSPasteboard, client: DeepSeekClient.Factory?, settings: @escaping () -> Void) {
        self.board = board
        self.client = client
        self.settings = settings
    }

    func translate(in app: NSRunningApplication?, anchorPointer: CGPoint? = nil) {
        onBeginPresentation?()
        if state.pinned || hasEditedInput { generation = UUID() }
        else { dismiss() }
        let session = generation
        let pointer = anchorPointer ?? NSEvent.mouseLocation
        let previous = pending
        pending = Task { [weak self] in
            // 前一次模拟复制可能仍在还原剪贴板，先等它完成，再读取新选区。
            await previous?.value
            guard let self, session == generation else { return }
            defer { if session == generation { pending = nil } }
            guard let app else { return }
            if !app.isActive {
                // 从菜单触发时，系统可能正在把焦点还给选区所在的窗口。
                for _ in 0..<12 where !app.isActive && session == generation {
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
            guard session == generation, app.isActive else { return }
            let result: Result<SelectedPassage, SelectionIssue>
            do {
                result = .success(try await SelectionReader.read(in: app, board: board, copyStarted: copyStarted, copyFinished: copyFinished))
            } catch { result = .failure(error as? SelectionIssue ?? .noText) }
            guard session == generation, app.isActive else { return }
            present(result, pointer: pointer)
        }
    }

    /// 已有辅助功能直接读取到的选区文本时，跳过剪贴板回退并直接展示翻译框。
    func presentPassage(_ passage: SelectedPassage, pointer: CGPoint) {
        onBeginPresentation?()
        if state.pinned || hasEditedInput { generation = UUID() }
        else { dismiss() }
        present(.success(passage), pointer: pointer)
    }

    func present(_ result: Result<SelectedPassage, SelectionIssue>, pointer: CGPoint) {
        onBeginPresentation?()
        let passage = try? result.get()
        if hasEditedInput {
            guard let passage else { return }
            if passage.text == editor?.input { focusDraft(); return }
            guard canDiscardInput() else { return }
        }
        let issue: SelectionIssue?
        if case .failure(let error) = result { issue = error } else { issue = nil }
        let screens = ClipScreen.connected
        let selectionScreen = passage?.bounds.flatMap { rect in
            screens.first { $0.quartz.contains(CGPoint(x: rect.midX, y: rect.midY)) }
        }
        guard let screen = selectionScreen ?? ClipAnchor.resolve(caret: nil, selectionLength: nil, pointer: pointer, screens: screens)?.screen else { return }
        let anchor = passage?.bounds.flatMap { selectionScreen?.appKitRect($0) } ?? CGRect(origin: pointer, size: .zero)
        let editor = TextTranslator(text: passage?.text ?? "", notice: "", client: client)
        self.editor?.model.stop()
        speech.stop()
        state.chooser = nil
        self.editor = editor
        initialInput = editor.input

        let width: CGFloat = issue == nil ? 676 : 390
        let initial = Self.frame(near: anchor, visible: screen.visible, height: issue == nil ? 200 : 100, width: width)
        let window = panel ?? makePanel(frame: initial)
        if panel == nil {
            panel = window
            watchDismissal(of: window)
        }
        let view = SelectionResultView(editor: editor, model: editor.model, state: state, speech: speech,
            issue: issue, board: board, settings: { [weak self] in
                guard let self else { return }
                if !hasEditedInput { dismiss() }
                settings()
            }, close: { [weak self] in self?.requestDismiss() }, resize: { [weak self, weak window, weak editor] height in
                // 在 SwiftUI 完成本轮布局后再调整系统窗口，避免尺寸变化反复触发布局。
                DispatchQueue.main.async {
                    guard let self, let window, let editor, self.panel === window, self.editor === editor else { return }
                    let visible = self.state.pinned ? window.screen?.visibleFrame ?? screen.visible : screen.visible
                    var frame = Self.frame(near: anchor, visible: visible, height: height, width: width)
                    if self.state.pinned {
                        let usable = visible.insetBy(dx: 6, dy: 6)
                        frame.origin.x = min(max(window.frame.minX, usable.minX), usable.maxX - frame.width)
                        frame.origin.y = min(max(window.frame.maxY - frame.height, usable.minY), usable.maxY - frame.height)
                    }
                    if frame != window.frame { window.setFrame(frame, display: true) }
                }
            })
        let host = SelectionHostingView(rootView: view)
        host.safeAreaRegions = []
        host.sizingOptions = []
        window.contentView = host
        if !state.pinned { window.setFrame(initial, display: false) }
        window.orderFrontRegardless()
        if passage != nil { editor.run() }
    }

    private func makePanel(frame: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "划词翻译"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    private func watchDismissal(of panel: NSPanel) {
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            guard let self, event.type != .keyDown || event.keyCode == 53 else { return }
            if state.chooser != nil { state.chooser = nil }
            else { dismissIfTransient() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self, weak panel] event in
            guard let self, let panel else { return event }
            let window = event.window ?? NSApp.keyWindow
            let inside = window === panel || window?.parent === panel
            if event.type == .keyDown, event.keyCode == 53 {
                if (window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return event }
                if inside, event.isARepeat { return nil }
            }
            if state.chooser != nil {
                if event.type == .keyDown, event.keyCode == 53, inside { state.chooser = nil; return nil }
                return event
            }
            if event.type == .keyDown {
                if event.keyCode == 53, inside { requestDismiss(); return nil }
                if event.keyCode == 53 { dismissIfTransient() }
            } else if !inside { dismissIfTransient() }
            return event
        }) { monitors.append(local) }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismissIfTransient() }
            }
    }

    func dismissIfTransient() {
        guard !state.pinned, !hasEditedInput, !confirming else { return }
        dismiss()
    }

    func focusDraft() {
        state.chooser = nil
        panel?.makeKeyAndOrderFront(nil)
    }

    private func canDiscardInput() -> Bool {
        guard !confirming else { return false }
        guard hasEditedInput else { return true }
        confirming = true
        defer { confirming = false }
        let session = generation
        let accepted = confirmDiscard()
        guard generation == session else { return false }
        if !accepted { focusDraft() }
        return accepted
    }

    func requestDismiss() {
        if canDiscardInput() { dismiss() }
    }

    static func frame(near rect: CGRect, visible: CGRect, height: CGFloat, width: CGFloat = 676) -> CGRect {
        let area = visible.insetBy(dx: 6, dy: 6)
        let w = min(width, area.width), h = min(height, area.height)
        let below = rect.minY - area.minY - 10, above = area.maxY - rect.maxY - 10
        let y = below >= h || below >= above ? rect.minY - 10 - h : rect.maxY + 10
        return CGRect(x: min(max(rect.minX, area.minX), area.maxX - w),
                      y: min(max(y, area.minY), area.maxY - h), width: w, height: h)
    }

    func dismiss() {
        generation = UUID()
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
        state.pinned = false
        state.chooser = nil
        speech.stop()
        editor?.model.stop()
        editor = nil
        initialInput = ""
        panel?.close()
        panel = nil
    }
}

private final class SelectionHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
