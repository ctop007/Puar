import AppKit

@MainActor
final class PinEditor: NSObject, NSWindowDelegate {
    let window: NSPanel
    let canvas: MarkCanvas
    var hasPendingChanges: Bool { canvas.hasPendingChanges }
    private var completion: ((CGImage?) -> Void)?
    private var result: CGImage?
    private var palette: RegionStylePalette?
    private let toolbarWidth: CGFloat
    private lazy var toolbar = RegionToolbar(pinEditorWidth: toolbarWidth, target: self, action: #selector(choose(_:)))

    init(image: CGImage, size: CGSize, screen: NSScreen?, completion: @escaping (CGImage?) -> Void) {
        self.completion = completion
        canvas = MarkCanvas(RegionSnapshot(image: image, frame: CGRect(origin: .zero, size: size)))
        let safe = (screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 800, height: 600)
        let width = min(max(size.width + 24, 580), safe.width)
        let height = min(max(size.height + 120, 300), max(160, safe.height - 40))
        toolbarWidth = min(568, width - 12)
        let content = CGRect(x: safe.midX - width / 2, y: safe.midY - height / 2, width: width, height: height)
        window = NSPanel(contentRect: content, styleMask: [.titled, .closable, .resizable],
                         backing: .buffered, defer: false)
        super.init()
        window.title = "贴图标注"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .floating
        window.delegate = self
        let root = NSView(frame: CGRect(origin: .zero, size: content.size))
        window.contentView = root
        let toolsHeight = toolbar.frame.height + RegionStylePalette.height + 12
        canvas.frame = CGRect(x: 0, y: toolsHeight, width: width, height: max(1, height - toolsHeight))
        canvas.autoresizingMask = [.width, .height]
        root.addSubview(canvas)
        toolbar.setFrameOrigin(CGPoint(x: (width - toolbar.frame.width) / 2, y: RegionStylePalette.height + 8))
        toolbar.autoresizingMask = [.minXMargin, .maxXMargin]
        root.addSubview(toolbar)
        window.contentMinSize = CGSize(width: toolbar.frame.width + 10, height: toolsHeight + 50)
        for case let button as RegionToolButton in toolbar.subviews {
            switch button.item {
            case .finishAnnotation: button.keyEquivalent = "\r"
            case .cancel: button.keyEquivalent = "\u{1b}"
            case .undo: button.keyEquivalent = "z"; button.keyEquivalentModifierMask = .command
            case .redo: button.keyEquivalent = "z"; button.keyEquivalentModifierMask = [.command, .shift]
            default: break
            }
        }
        canvas.onChange = { [weak self] in self?.updateControls() }
        select(canvas.tool)
        window.initialFirstResponder = canvas
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    func cancel() { window.close() }
    func confirmDiscard(_ discard: @escaping () -> Void) {
        guard window.attachedSheet == nil else { return }
        canvas.finishText()
        guard hasPendingChanges else { discard(); return }
        show()
        let alert = NSAlert()
        alert.messageText = "放弃这张贴图的标注？"
        alert.addButton(withTitle: "继续编辑").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "放弃标注").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { response in
            if response == .alertSecondButtonReturn { discard() }
        }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmDiscard { [weak self] in self?.cancel() }
        return false
    }
    func windowWillClose(_ notification: Notification) {
        canvas.onChange = nil
        canvas.cancelRedaction()
        let callback = completion
        completion = nil
        callback?(result)
    }

    private func select(_ tool: AnnotationTool) {
        canvas.finishText()
        canvas.tool = tool
        palette?.removeFromSuperview()
        palette = nil
        if tool != .select, let root = window.contentView {
            let options = RegionStylePalette(canvas: canvas, availableWidth: toolbarWidth) { [weak self] choice in
                guard let self else { return }
                choice.apply(to: self.canvas) { self.redactText() }
                self.updateControls()
            }
            options.setFrameOrigin(CGPoint(x: (root.bounds.width - options.frame.width) / 2, y: 4))
            options.autoresizingMask = [.minXMargin, .maxXMargin]
            root.addSubview(options)
            palette = options
        }
        updateControls()
        window.makeFirstResponder(canvas)
    }
    private func updateControls() {
        window.title = canvas.isRedacting ? "正在打码…" : "贴图标注"
        for case let button as RegionToolButton in toolbar.subviews { button.update(canvas: canvas) }
        palette?.update(canvas)
    }
    @objc private func choose(_ button: RegionToolButton) {
        if canvas.isRedacting {
            if button.item == .cancel { canvas.cancelRedaction() }
            return
        }
        if let tool = button.item.tool { select(tool); return }
        switch button.item {
        case .undo: canvas.undoMark()
        case .redo: canvas.redoMark()
        case .cancel: confirmDiscard { [weak self] in self?.cancel() }
        case .finishAnnotation:
            guard let image = canvas.flattened() else { NSSound.beep(); return }
            result = image
            window.close()
        default: break
        }
    }
    private func redactText() {
        canvas.toggleRedaction { [weak self] result in
            guard let self, window.attachedSheet == nil else { return }
            switch result {
            case .success(0):
                let alert = NSAlert()
                alert.messageText = "未识别到手机号、邮箱或证件号码"
                alert.beginSheetModal(for: window) { _ in }
            case .success: break
            case .failure(let error):
                NSAlert(error: error).beginSheetModal(for: window) { _ in }
            }
        }
    }
}
