import AppKit

@MainActor
final class ClipPreviewPanel: NSPanel {
    private(set) var itemID: UUID
    private var preferredSize: CGSize
    private var dockingArea: CGRect?
    private var loadImage: Task<Void, Never>?
    override var canBecomeKey: Bool { true }

    private static let minimum = CGSize(width: 160, height: 100)
    private static let panelStyle: NSWindow.StyleMask = [.titled, .closable, .resizable, .nonactivatingPanel]
    private static let textFont = NSFont.systemFont(ofSize: 14.5)
    private static let textInset = NSSize(width: 22, height: 16)
    private static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.lineBreakMode = .byWordWrapping
        return style
    }()

    init?(item: ClipItem, owner: ClipboardController, parent: NSPanel, screen: NSRect) {
        itemID = item.id
        let thumbnail = item.thumbnail.flatMap(NSImage.init(data:))
        preferredSize = Self.previewSize(text: item.text, image: thumbnail)
        guard let dock = Self.placement(beside: parent.frame, in: screen, size: preferredSize) else { return nil }
        super.init(contentRect: Self.contentRect(forFrameRect: dock.frame, styleMask: Self.panelStyle),
                   styleMask: Self.panelStyle, backing: .buffered, defer: false)
        title = item.isImage ? "图片预览" : "文本预览"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = parent.level
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        backgroundColor = ClipPalette.surface
        titlebarAppearsTransparent = true
        toolbarStyle = .unified
        standardWindowButton(.zoomButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        minSize = Self.minimum
        apply(dock)
        display(item: item, owner: owner)
    }

    /// 预览展开期间切换选中记录时，原地刷新预览内容与停靠尺寸，避免反复销毁重建窗口闪烁。
    @discardableResult
    func update(item: ClipItem, owner: ClipboardController, beside parent: CGRect, in screen: CGRect) -> Bool {
        let thumbnail = item.thumbnail.flatMap(NSImage.init(data:))
        let nextSize = Self.previewSize(text: item.text, image: thumbnail)
        guard let dock = Self.placement(beside: parent, in: screen, size: nextSize) else { return false }
        itemID = item.id
        preferredSize = nextSize
        apply(dock)
        display(item: item, owner: owner)
        return true
    }

    private func display(item: ClipItem, owner: ClipboardController) {
        loadImage?.cancel()
        loadImage = nil
        title = item.isImage ? "图片预览" : "文本预览"
        let thumbnail = item.thumbnail.flatMap(NSImage.init(data:))
        if item.isImage {
            let view = ClipMattedImageView()
            view.image = thumbnail
            view.setAccessibilityLabel(item.title)
            contentView = view
            initialFirstResponder = nil
            if isKeyWindow { makeFirstResponder(nil) }
            loadImage = Task { [weak view] in
                guard let data = try? await owner.imageData(for: item), !Task.isCancelled,
                      let image = NSImage(data: data) else { return }
                view?.image = image
            }
        } else {
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.drawsBackground = true
            scroll.backgroundColor = ClipPalette.surface
            HandworkSlimScrollInstaller.apply(to: scroll)
            contentView = scroll
            let text = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
            text.isEditable = false
            text.isSelectable = true
            text.isRichText = false
            text.drawsBackground = false
            text.textContainerInset = Self.textInset
            text.isVerticallyResizable = true
            text.isHorizontallyResizable = false
            text.autoresizingMask = [.width]
            text.textContainer?.widthTracksTextView = true
            text.textContainer?.lineFragmentPadding = 0
            text.textStorage?.setAttributedString(NSAttributedString(string: item.text, attributes: Self.textAttributes))
            scroll.documentView = text
            initialFirstResponder = text
            if isKeyWindow { makeFirstResponder(text) }
            text.scrollToBeginningOfDocument(nil)
        }
    }

    func dismiss() {
        loadImage?.cancel()
        parent?.removeChildWindow(self)
        orderOut(nil)
    }

    func redock(beside parent: CGRect, in screen: CGRect) -> Bool {
        guard let dock = Self.placement(beside: parent, in: screen, size: preferredSize) else { return false }
        apply(dock)
        return true
    }

    private static var textAttributes: [NSAttributedString.Key: Any] {
        [.font: textFont, .foregroundColor: ClipPalette.ink, .paragraphStyle: paragraph]
    }

    private static func previewSize(text: String, image: NSImage?) -> CGSize {
        let content: CGSize
        if let image, image.size.width > 0, image.size.height > 0 {
            let scale = min(760 / image.size.width, 520 / image.size.height)
            let padding = 2 * ClipMattedImageView.previewPadding
            content = CGSize(width: max(250, ceil(image.size.width * scale) + padding),
                             height: max(120, ceil(image.size.height * scale) + padding))
        } else {
            let sample = String(text.prefix(8192)) as NSString
            let measured = sample.boundingRect(with: NSSize(width: 580, height: CGFloat.greatestFiniteMagnitude),
                                               options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: textAttributes)
            content = CGSize(width: max(340, ceil(measured.width) + 2 * textInset.width),
                             height: min(510, max(116, ceil(measured.height) + 2 * textInset.height)))
        }
        return frameRect(forContentRect: CGRect(origin: .zero, size: content), styleMask: panelStyle).size
    }

    struct Dock {
        let frame: CGRect
        let area: CGRect
    }

    static func placement(beside parent: CGRect, in screen: CGRect, size: CGSize) -> Dock? {
        let gap: CGFloat = 10
        let bounds = screen.insetBy(dx: gap, dy: gap)
        guard screen.width >= minimum.width + 2 * gap, screen.height >= minimum.height + 2 * gap else { return nil }
        let sides: [(edge: CGRectEdge, space: CGFloat)] = [
            (.maxXEdge, bounds.maxX - parent.maxX - gap), (.minXEdge, parent.minX - gap - bounds.minX),
            (.maxYEdge, bounds.maxY - parent.maxY - gap), (.minYEdge, parent.minY - gap - bounds.minY)
        ]
        var best: (scale: CGFloat, area: CGFloat, dock: Dock)?
        for (edge, space) in sides where space > 0 {
            let area = bounds.divided(atDistance: space, from: edge).slice
            guard area.width >= minimum.width, area.height >= minimum.height else { continue }
            let scale = min(1, area.width / size.width, area.height / size.height)
            let areaSize = area.width * area.height
            // 优先保留原尺寸，同样清晰时选择余地更大的一侧。
            if let best, (scale, areaSize) <= (best.scale, best.area) { continue }
            let width = max(minimum.width, floor(size.width * scale))
            let height = max(minimum.height, floor(size.height * scale))
            let topAligned = edge == .maxXEdge || edge == .minXEdge
            let proposed = CGRect(x: parent.midX - width / 2, y: topAligned ? parent.maxY - height : parent.midY - height / 2,
                                  width: width, height: height)
            best = (scale, areaSize, Dock(frame: bounded(proposed, in: area), area: area))
        }
        return best?.dock
    }

    private func apply(_ dock: Dock) {
        dockingArea = dock.area
        maxSize = dock.area.size
        setFrame(dock.frame, display: isVisible)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        constrainedToDock(super.constrainFrameRect(frameRect, to: screen))
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(constrainedToDock(frameRect), display: flag)
    }

    override func setFrameOrigin(_ point: NSPoint) {
        super.setFrameOrigin(constrainedToDock(CGRect(origin: point, size: frame.size)).origin)
    }

    private func constrainedToDock(_ frame: CGRect) -> CGRect {
        dockingArea.map { Self.bounded(frame, in: $0) } ?? frame
    }

    private static func bounded(_ frame: CGRect, in area: CGRect) -> CGRect {
        let width = min(max(frame.width, minimum.width), area.width)
        let height = min(max(frame.height, minimum.height), area.height)
        return CGRect(x: max(area.minX, min(frame.minX, area.maxX - width)),
                      y: max(area.minY, min(frame.minY, area.maxY - height)), width: width, height: height)
    }
}

/// 图片卡片与原图预览使用同一块底板，浅暗格也能衬出透明图片的边缘。
final class ClipMattedImageView: NSImageView {
    static let previewPadding: CGFloat = 20
    var padding = previewPadding
    var margin: CGFloat = 12
    private static let checks = NSColor(patternImage: NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
        NSColor.gray.withAlphaComponent(0.085).setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        NSRect(x: 8, y: 8, width: 8, height: 8).fill()
        return true
    })

    override init(frame: NSRect) {
        super.init(frame: frame)
        imageScaling = .scaleProportionallyUpOrDown
        imageAlignment = .alignCenter
    }
    required init?(coder: NSCoder) { nil }
    override var wantsUpdateLayer: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let pixel = ClipPalette.hairline(in: self)
        let mat = bounds.insetBy(dx: margin + pixel / 2, dy: margin + pixel / 2)
        guard !mat.isEmpty else { return }
        let outline = NSBezierPath(roundedRect: mat, xRadius: 8, yRadius: 8)
        ClipPalette.canvas.setFill()
        outline.fill()
        Self.checks.setFill()
        outline.fill()
        ClipPalette.border.setStroke()
        outline.lineWidth = pixel
        outline.stroke()
        let content = bounds.insetBy(dx: padding, dy: padding)
        if !content.isEmpty { cell?.draw(withFrame: content, in: self) }
    }
}
