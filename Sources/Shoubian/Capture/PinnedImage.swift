import AppKit
import CoreImage

@MainActor
final class PinnedImage: NSObject, NSWindowDelegate, Identifiable, NSMenuItemValidation {
    enum TextExtraction: Equatable {
        case idle, recognizing, finished(CaptureTextCopy)

        var feedback: String? {
            guard case .finished(let result) = self else { return nil }
            return result.count > 0 ? "已提取" : result.message
        }
    }

    let id = UUID()
    let window: PinPanel
    let surface = PinSurface()
    let name: String
    private(set) var image: NSImage
    private(set) var bitmap: CGImage
    private(set) var baseSize: CGSize
    var picture: NSImageView { surface.picture }
    var imageFrame: CGRect { window.convertToScreen(surface.imageRect) }
    private(set) var collapsed = false
    private(set) var hidden = false
    private(set) var shadowEnabled: Bool
    private(set) var strength: PinShadowStrength
    private let preferences: UserDefaults
    private let shadowView = PinShadowView()
    private var shadowPanel: NSPanel?
    private var placing = false
    private var animatingSize = false
    private(set) var editor: PinEditor? {
        willSet { collection?.objectWillChange.send() }
    }
    private(set) var writing = false {
        willSet { collection?.objectWillChange.send() }
    }
    private var isClosed = false
    private var recognition: Task<Int, Never>?
    private var feedbackExpiry: Task<Void, Never>?
    private(set) var textExtraction: TextExtraction = .idle {
        willSet { if newValue != textExtraction { collection?.objectWillChange.send() } }
    }
    private static let rendering = CIContext()
    weak var collection: PinCollection?
    var screenID: CGDirectDisplayID?
    var changed: (() -> Void)?
    var closed: (() -> Void)?

    init(_ source: RegionSnapshot, index: Int, defaults: UserDefaults = .standard) {
        name = "贴图 \(index)"
        bitmap = source.image; baseSize = source.frame.size
        image = NSImage(cgImage: source.image, size: baseSize)
        preferences = defaults
        shadowEnabled = defaults.object(forKey: "pin.shadow.enabled") as? Bool ?? true
        strength = defaults.string(forKey: "pin.shadow.strength").flatMap(PinShadowStrength.init(rawValue:)) ?? .light
        window = PinPanel(contentRect: source.frame.integral, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        super.init()
        window.title = name
        window.delegate = self; window.isReleasedWhenClosed = false; window.hidesOnDeactivate = false
        window.backgroundColor = .clear; window.isOpaque = false; window.hasShadow = false
        window.level = .floating; window.acceptsMouseMovedEvents = true; window.isRestorable = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        surface.pin = self; picture.image = image; picture.setAccessibilityLabel(name)
        window.contentView = surface; window.initialFirstResponder = surface
        let menu = makeMenu()
        surface.menu = menu; picture.menu = menu
        screenID = NSScreen.screens.first { $0.frame.contains(CGPoint(x: source.frame.midX, y: source.frame.midY)) }?.captureDisplayID
        place(source.frame, fit: true)
    }

    private var display: NSScreen? {
        NSScreen.screens.first { $0.captureDisplayID == screenID } ?? window.screen ?? NSScreen.main
    }
    private func place(_ proposed: CGRect, fit: Bool = false, animated: Bool = false) {
        var rect = proposed
        if fit, let safe = display?.visibleFrame {
            let factor = min(1, safe.width / rect.width, safe.height / rect.height)
            rect.size = CGSize(width: rect.width * factor, height: rect.height * factor)
            rect = CaptureGeometry.inside(rect, safe)
        }
        // 窗口服务器按整点定位窗口，Retina 屏幕上的单像素微调由窗口内的内容偏移实现。
        let outer = rect.integral
        placing = true
        animatingSize = animated && window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(outer, display: animatingSize, animate: animatingSize)
        animatingSize = false
        surface.imageRect = rect.offsetBy(dx: -outer.minX, dy: -outer.minY)
        surface.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        placing = false
        updateShadow()
    }
    func moveImage(to origin: CGPoint) { place(CGRect(origin: origin, size: imageFrame.size)) }
    func dragCorner(_ corner: SelectionHandle, of frame: CGRect, dx: CGFloat, dy: CGFloat) {
        let ratio = baseSize.width / baseSize.height
        let horizontal = dx * CGFloat(corner.x), vertical = dy * CGFloat(corner.y) * ratio
        let w = max(min(baseSize.width, 16), frame.width + (abs(horizontal) >= abs(vertical) ? horizontal : vertical))
        let h = w / ratio
        place(CGRect(x: corner.x < 0 ? frame.maxX - w : frame.minX,
                     y: corner.y < 0 ? frame.maxY - h : frame.minY, width: w, height: h))
    }
    private func setScale(_ requested: CGFloat, fittingScreen: Bool = false) {
        var scale = max(min(1, 12 / max(baseSize.width, baseSize.height)), min(8, requested))
        let safe = display?.visibleFrame
        if fittingScreen, let safe {
            scale = min(scale, safe.width / baseSize.width, safe.height / baseSize.height)
        }
        let size = CGSize(width: baseSize.width * scale, height: baseSize.height * scale)
        let frame = imageFrame
        var rect = CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
        if let safe {
            if size.width <= safe.width { rect.origin.x = max(safe.minX, min(safe.maxX - size.width, rect.minX)) }
            if size.height <= safe.height { rect.origin.y = max(safe.minY, min(safe.maxY - size.height, rect.minY)) }
        }
        place(rect, animated: fittingScreen)
    }
    @objc func resetActualSize() {
        noteDisplay()
        setScale(1, fittingScreen: true)
    }
    func zoom(by factor: CGFloat) { setScale(imageFrame.width * factor / baseSize.width) }
    func constrain() {
        guard let screen = display else { return }
        screenID = screen.captureDisplayID
        place(imageFrame, fit: true)
    }
    func updateShadow() {
        guard window.isVisible, shadowEnabled, !collapsed, !hidden else {
            if let panel = shadowPanel {
                if panel.parent === window { window.removeChildWindow(panel) }
                panel.orderOut(nil)
            }
            return
        }
        let rect = imageFrame
        let frame = rect.insetBy(dx: -PinShadowView.margin, dy: -PinShadowView.margin).integral
        let panel: NSPanel
        if let existing = shadowPanel { panel = existing } else {
            panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.ignoresMouseEvents = true; panel.isOpaque = false; panel.backgroundColor = .clear
            panel.hasShadow = false; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
            panel.isExcludedFromWindowsMenu = true; panel.isRestorable = false
            panel.setAccessibilityElement(false)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.contentView = shadowView; shadowPanel = panel
        }
        panel.level = window.level
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        shadowView.silhouette = rect.offsetBy(dx: -frame.minX, dy: -frame.minY)
        shadowView.strength = strength; shadowView.hovered = surface.hovered; shadowView.needsDisplay = true
        if panel.parent !== window { window.addChildWindow(panel, ordered: .below) }
    }
    private func orderOut() {
        editor?.window.orderOut(nil)
        window.orderOut(nil)
        surface.setHovered(false)
        updateShadow()
    }
    func setHidden(_ hide: Bool) {
        guard hidden != hide else { return }
        hidden = hide
        if hide {
            orderOut()
        } else if !collapsed {
            window.orderFrontRegardless()
            updateShadow()
            editor?.window.orderFrontRegardless()
        }
    }
    @objc func collapse() { collapsed = true; orderOut(); changed?() }
    func reveal() {
        collapsed = false; hidden = false
        if display?.visibleFrame.intersects(imageFrame) != true { constrain() }
        window.orderFrontRegardless(); updateShadow()
        editor?.window.orderFrontRegardless()
        changed?()
    }
    @objc func close() { window.close() }
    @objc func requestClose() {
        guard !writing, window.attachedSheet == nil else { reveal(); return }
        guard let editor else { close(); return }
        if hidden || collapsed { reveal() }
        editor.confirmDiscard { [weak self] in self?.close() }
    }
    // 编辑器完成前，原图可能还包含刚被遮挡的隐私信息，所有对外输出共用这道检查。
    func canOutputImage() -> Bool {
        guard !isClosed else { return false }
        guard editor == nil else { annotate(); return false }
        return true
    }
    func windowDidResize(_ notification: Notification) {
        guard animatingSize else { return }
        surface.imageRect = surface.bounds
        surface.layoutSubtreeIfNeeded()
        updateShadow()
    }
    func windowDidMove(_ notification: Notification) {
        guard !placing else { return }
        updateShadow()
        noteDisplay()
    }
    func noteDisplay() {
        guard let id = window.screen?.captureDisplayID, id != screenID else { return }
        screenID = id; changed?()
    }
    func windowWillClose(_ notification: Notification) {
        isClosed = true
        cancelTextExtraction()
        editor?.cancel(); editor = nil
        if let panel = shadowPanel {
            if panel.parent === window { window.removeChildWindow(panel) }
            panel.close()
            shadowPanel = nil
        }
        closed?()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "", mods: NSEvent.ModifierFlags = [],
                 tag: Int = 0, in parent: NSMenu? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self; item.tag = tag; item.keyEquivalentModifierMask = mods
            (parent ?? menu).addItem(item)
        }
        func submenu(_ title: String, in parent: NSMenu? = nil) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let children = NSMenu(title: title); item.submenu = children; (parent ?? menu).addItem(item)
            return children
        }
        add("拷贝", #selector(copyImage), key: "c", mods: .command)
        add("识别并复制文字", #selector(extractTextFromMenu))
        add("保存至贴图库", #selector(saveToLibrary), key: "s", mods: .command)
        add("另存为…", #selector(saveAs), key: "s", mods: [.command, .shift])
        add("从文件打开…", #selector(openFile), key: "o", mods: .command)
        menu.addItem(.separator())
        add("标注", #selector(annotate), key: " ")
        menu.addItem(.separator())
        add(shadowEnabled ? "取消阴影" : "显示阴影", #selector(toggleShadow), key: "h")
        let shadow = submenu("阴影强度")
        for (index, value) in PinShadowStrength.allCases.enumerated() {
            add(value.rawValue, #selector(setShadow(_:)), tag: index, in: shadow)
        }
        for (percent, key) in [(50, "0"), (100, "1"), (200, "2")] {
            add("\(percent)%", #selector(scaleFromMenu(_:)), key: key, tag: percent)
        }
        add("还原原始尺寸", #selector(resetActualSize), key: "0", mods: .command)
        let arrows = [NSLeftArrowFunctionKey, NSRightArrowFunctionKey, NSUpArrowFunctionKey, NSDownArrowFunctionKey]
            .map { String(UnicodeScalar($0)!) }
        for (i, name) in ["向左", "向右", "向上", "向下"].enumerated() {
            add(name + "位移一个像素", #selector(nudge(_:)), key: arrows[i], tag: i)
        }
        for (i, entry) in [
            ("向左旋转", CGImagePropertyOrientation.left), ("向右旋转", .right),
            ("水平翻转", .upMirrored), ("垂直翻转", .downMirrored)
        ].enumerated() {
            add(entry.0, #selector(transform(_:)), key: arrows[i], mods: .command, tag: Int(entry.1.rawValue))
        }
        let more = submenu("更多操作")
        add("置顶", #selector(toggleLevel), in: more)
        add("折叠到屏幕边缘", #selector(collapse), in: more)
        add("放大", #selector(larger), in: more); add("缩小", #selector(smaller), in: more)
        let opacity = submenu("不透明度", in: more)
        for percent in [100, 75, 50, 25] { add("\(percent)%", #selector(setOpacity(_:)), tag: percent, in: opacity) }
        menu.addItem(.separator())
        add("关闭贴图", #selector(requestClose), key: "w", mods: .command)
        add("关闭全部贴图…", #selector(closePins), key: "w", mods: [.command, .shift])
        add("隐藏全部贴图", #selector(toggleHiddenPins))
        return menu
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleShadow): item.title = shadowEnabled ? "取消阴影" : "显示阴影"
        case #selector(setShadow(_:)): item.state = shadowEnabled && PinShadowStrength.allCases[item.tag] == strength ? .on : .off
        case #selector(setOpacity(_:)): item.state = Int((picture.alphaValue * 100).rounded()) == item.tag ? .on : .off
        case #selector(scaleFromMenu(_:)): item.state = abs(imageFrame.width / baseSize.width * 100 - CGFloat(item.tag)) < 0.01 ? .on : .off
        case #selector(toggleLevel): item.state = window.level == .floating ? .on : .off
        case #selector(toggleHiddenPins): item.title = collection?.hasHiddenPins == true ? "显示全部贴图" : "隐藏全部贴图"
        case #selector(annotate): item.title = editor == nil ? "标注" : "继续标注"
        case #selector(transform(_:)), #selector(copyImage): return editor == nil
        case #selector(extractTextFromMenu): return editor == nil && textExtraction != .recognizing
        case #selector(saveAs), #selector(saveToLibrary): return editor == nil && !writing && window.attachedSheet == nil
        case #selector(requestClose): return !writing && window.attachedSheet == nil
        default: break
        }
        return true
    }
    @objc private func larger() { zoom(by: 1.25) }
    @objc private func smaller() { zoom(by: 1 / 1.25) }
    @objc private func scaleFromMenu(_ item: NSMenuItem) { setScale(CGFloat(item.tag) / 100) }
    @objc private func setOpacity(_ item: NSMenuItem) { surface.setOpacity(CGFloat(item.tag) / 100) }
    @objc private func toggleLevel() { window.level = window.level == .floating ? .normal : .floating; updateShadow() }
    @objc private func toggleShadow() {
        shadowEnabled.toggle(); preferences.set(shadowEnabled, forKey: "pin.shadow.enabled"); updateShadow()
    }
    @objc private func setShadow(_ item: NSMenuItem) {
        strength = PinShadowStrength.allCases[item.tag]; shadowEnabled = true
        preferences.set(strength.rawValue, forKey: "pin.shadow.strength"); preferences.set(true, forKey: "pin.shadow.enabled")
        updateShadow()
    }
    @objc private func nudge(_ item: NSMenuItem) {
        let delta = 1 / (window.screen?.backingScaleFactor ?? 1)
        let direction = [CGPoint(x: -delta, y: 0), CGPoint(x: delta, y: 0), CGPoint(x: 0, y: delta), CGPoint(x: 0, y: -delta)][item.tag]
        let frame = imageFrame; moveImage(to: CGPoint(x: frame.minX + direction.x, y: frame.minY + direction.y)); noteDisplay()
    }
    @objc private func transform(_ item: NSMenuItem) {
        guard editor == nil, let orientation = CGImagePropertyOrientation(rawValue: UInt32(item.tag)) else { return }
        let output = CIImage(cgImage: bitmap).oriented(orientation)
        guard let next = Self.rendering.createCGImage(output, from: output.extent) else { NSSound.beep(); return }
        let size = [.left, .right].contains(orientation) ? CGSize(width: baseSize.height, height: baseSize.width) : baseSize
        replace(with: next, size: size)
    }
    func replace(with next: CGImage, size: CGSize) {
        cancelTextExtraction()
        let scale = imageFrame.width / baseSize.width
        bitmap = next; baseSize = size
        image = NSImage(cgImage: next, size: size); picture.image = image
        setScale(scale); changed?()
    }
    @objc private func copyImage() {
        if let collection { _ = collection.copy(self); return }
        guard canOutputImage() else { return }
        if CaptureController.copy(bitmap) { cancelTextExtraction() } else { NSSound.beep() }
    }

    @discardableResult
    func copyRecognizedText() async -> Int {
        guard !Task.isCancelled, canOutputImage() else { return 0 }
        if let recognition { return await recognition.value }
        feedbackExpiry?.cancel()
        textExtraction = .recognizing
        let image = bitmap, board = collection?.pasteboard ?? .general
        let change = board.changeCount
        let work = Task { [weak self] in
            let text = await CaptureTextCopy.recognizedText(in: image)
            guard !Task.isCancelled, let self else { return 0 }
            let result = CaptureTextCopy.write(text, to: board, ifUnchangedSince: change)
            recognition = nil
            textExtraction = .finished(result)
            if case .copied = result { collection?.didCopy?() }
            feedbackExpiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                textExtraction = .idle
                feedbackExpiry = nil
            }
            return result.count
        }
        recognition = work
        return await work.value
    }

    func cancelTextExtraction() {
        recognition?.cancel(); recognition = nil
        feedbackExpiry?.cancel(); feedbackExpiry = nil
        textExtraction = .idle
    }

    @objc private func extractTextFromMenu() {
        Task {
            await copyRecognizedText()
            if case .finished(let result) = textExtraction {
                collection?.showTextFeedback?(result, imageFrame)
            }
        }
    }
    @objc private func saveAs() {
        guard !writing, window.attachedSheet == nil, canOutputImage() else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.png]
        let name = CaptureSaveName(panel: panel), current = bitmap
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            self.write { try await CapturePNG.write(current, to: url, automaticStem: name.automaticStem(for: url)) }
        }
    }
    @objc func saveToLibrary() {
        guard !writing, window.attachedSheet == nil, let collection, canOutputImage() else { return }
        let current = bitmap
        write { try await collection.store(current) }
    }
    private func write(_ output: @escaping () async throws -> URL) {
        writing = true
        Task {
            defer { writing = false }
            do {
                let saved = try await output()
                if !isClosed { collection?.didSave?(saved, imageFrame) }
            }
            catch { if window.isVisible { _ = await NSAlert(error: error).beginSheetModal(for: window) } }
        }
    }
    @objc private func openFile() { collection?.openImages(from: window) }
    @objc private func toggleHiddenPins() { if let collection { collection.setAllHidden(!collection.hasHiddenPins) } }
    @objc private func closePins() { collection?.confirmCloseAll(from: window) }
    @objc func annotate() {
        guard !isClosed, window.attachedSheet == nil else { return }
        if hidden || collapsed { reveal() }
        if let editor { editor.show(); return }
        cancelTextExtraction()
        let original = bitmap, size = baseSize
        let edit = PinEditor(image: original, size: size, screen: display) { [weak self] result in
            guard let self else { return }
            self.editor = nil
            if let result, self.bitmap === original, result !== original { self.replace(with: result, size: size) }
        }
        editor = edit; edit.show()
    }
}
