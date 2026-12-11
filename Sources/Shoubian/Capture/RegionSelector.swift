import AppKit
import SwiftUI

struct SelectionHandle {
    // 边线中点只沿一个轴移动，角点可沿两个轴移动。
    let x, y: Int

    static let all = [
        Self(x: -1, y: -1), Self(x: 0, y: -1), Self(x: 1, y: -1),
        Self(x: -1, y: 0),                       Self(x: 1, y: 0),
        Self(x: -1, y: 1),  Self(x: 0, y: 1),  Self(x: 1, y: 1)
    ]

    func point(in box: CGRect) -> CGPoint {
        CGPoint(x: box.midX + CGFloat(x) * box.width / 2,
                y: box.midY + CGFloat(y) * box.height / 2)
    }

    func resized(_ box: CGRect, by delta: CGPoint, within bounds: CGRect) -> CGRect {
        var a = box.origin
        var b = CGPoint(x: box.maxX, y: box.maxY)
        if x < 0 { a.x = max(bounds.minX, min(a.x + delta.x, bounds.maxX)) }
        if x > 0 { b.x = max(bounds.minX, min(b.x + delta.x, bounds.maxX)) }
        if y < 0 { a.y = max(bounds.minY, min(a.y + delta.y, bounds.maxY)) }
        if y > 0 { b.y = max(bounds.minY, min(b.y + delta.y, bounds.maxY)) }
        return CaptureGeometry.box(a, b)
    }

    var cursor: NSCursor {
        if x == 0 { return .resizeUpDown }
        if y == 0 { return .resizeLeftRight }
        return .crosshair
    }
}

@MainActor
private final class CaptureDrawing: NSView {
    var paint: (() -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { paint?() }
}

@MainActor
private final class SelectionSizeBadge: NSView {
    private let label = NSTextField(labelWithString: "")
    private static let height: CGFloat = 24

    init(recording: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.27
        layer?.shadowRadius = 3
        layer?.shadowOffset = CGSize(width: 0, height: -1.5)

        let tint = recording ? recordingSelectionColor.withAlphaComponent(0.85)
            : NSColor(srgbRed: 0.055, green: 0.14, blue: 0.115, alpha: 0.78)
        let edge = recording ? NSColor.white.withAlphaComponent(0.44)
            : NSColor(srgbRed: 0.70, green: 0.93, blue: 0.83, alpha: 0.46)
        let glass = CapturePlateMaterial(frame: bounds, radius: Self.height / 2, tint: tint, edge: edge)
        glass.material = .hudWindow
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)

        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        label.textColor = NSColor(srgbRed: 0.93, green: 0.98, blue: 0.95, alpha: 1)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        isHidden = true
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func fit(_ text: String, maxWidth: CGFloat) {
        if label.stringValue != text { label.stringValue = text }
        let textSize = label.intrinsicContentSize
        // 为 NSTextField 内部左右绘制边距留足余量，避免四位数尺寸标签被截断成省略号。
        let size = CGSize(width: min(maxWidth, ceil(textSize.width) + 20), height: Self.height)
        guard frame.size != size else { return }
        setFrameSize(size)
        label.frame = CGRect(x: 6, y: floor((size.height - textSize.height) / 2),
                             width: max(0, size.width - 12), height: textSize.height)
        layer?.shadowPath = Capsule(style: .continuous).path(in: bounds).cgPath
    }
}

private struct LoupeSample {
    let column, row: Int
    let tile: CGImage
    let color: NSColor
    let hex: String
}

@MainActor
private final class PixelLoupe: NSVisualEffectView {
    private static let count = 11
    private static let cell: CGFloat = 14
    private static let footer: CGFloat = 45
    private static let side = CGFloat(count) * cell
    private static let naturalSize = CGSize(width: side, height: side + footer)
    private let source: CGImage
    private let bitmap: CGContext
    private let drawing = CaptureDrawing()
    private(set) var sample: LoupeSample? { didSet { drawing.needsDisplay = true } }
    var copyFailed = false { didSet { if copyFailed != oldValue { drawing.needsDisplay = true } } }

    init?(source: CGImage) {
        guard let bitmap = CGContext(data: nil, width: Self.count, height: Self.count, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        self.source = source
        self.bitmap = bitmap
        super.init(frame: CGRect(origin: .zero, size: Self.naturalSize))
        bitmap.interpolationQuality = .none
        bitmap.setBlendMode(.copy)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        drawing.frame = bounds
        drawing.paint = { [weak self] in self?.paint() }
        addSubview(drawing)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func hide() {
        guard !isHidden || sample != nil else { return }
        isHidden = true
        sample = nil
    }

    func follow(_ point: CGPoint, in area: CGRect) {
        guard source.width > 0, source.height > 0, area.width > 0, area.height > 0 else {
            hide()
            return
        }
        // 使用这块屏幕的原图尺寸分别换算两轴；显示坐标以原图左上角为零。
        let column = max(0, min(source.width - 1, Int((point.x - area.minX) * CGFloat(source.width) / area.width)))
        let row = max(0, min(source.height - 1, Int((area.maxY - point.y) * CGFloat(source.height) / area.height)))
        if column != sample?.column || row != sample?.row {
            sample = read(column: column, row: row)
            copyFailed = false
        }
        let safe = area.insetBy(dx: 6, dy: 6)
        let gap: CGFloat = 16
        let horizontal = max(point.x - safe.minX, safe.maxX - point.x) - gap
        let vertical = max(point.y - safe.minY, safe.maxY - point.y) - gap
        let natural = Self.naturalSize
        let fit = min(1, safe.width / natural.width, safe.height / natural.height,
                      max(horizontal / natural.width, vertical / natural.height))
        guard fit > 0 else { isHidden = true; return }
        let size = CGSize(width: natural.width * fit, height: natural.height * fit)
        let x = point.x + gap + size.width <= safe.maxX ? point.x + gap : point.x - gap - size.width
        let y = point.y - gap - size.height >= safe.minY ? point.y - gap - size.height : point.y + gap
        let frame = CaptureGeometry.inside(CGRect(origin: CGPoint(x: x, y: y), size: size), safe)
        if self.frame.size != size {
            setFrameSize(size)
            setBoundsSize(natural)
        }
        setFrameOrigin(CGPoint(x: floor(frame.minX), y: floor(frame.minY)))
        isHidden = sample == nil
    }

    private func read(column: Int, row: Int) -> LoupeSample? {
        let radius = Self.count / 2
        let wanted = CGRect(x: column - radius, y: row - radius, width: Self.count, height: Self.count)
        let clip = wanted.intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard let crop = source.cropping(to: clip) else { return nil }
        bitmap.clear(CGRect(x: 0, y: 0, width: Self.count, height: Self.count))
        // 屏幕边缘只画真实存在的像素，保留中心位置和缺失的空格。
        bitmap.draw(crop, in: CGRect(x: clip.minX - wanted.minX, y: wanted.maxY - clip.maxY,
                                     width: clip.width, height: clip.height))
        guard let tile = bitmap.makeImage(), let bytes = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let offset = radius * bitmap.bytesPerRow + radius * 4
        let alpha = Int(bytes[offset + 3])
        func channel(_ i: Int) -> Int { alpha == 0 ? 0 : min(255, (Int(bytes[offset + i]) * 255 + alpha / 2) / alpha) }
        let r = channel(0), g = channel(1), b = channel(2)
        let color = NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        return LoupeSample(column: column, row: row, tile: tile, color: color, hex: String(format: "#%02X%02X%02X", r, g, b))
    }

    private func paint() {
        guard let sample, let cg = NSGraphicsContext.current?.cgContext else { return }
        let grid = CGRect(x: 0, y: Self.footer, width: Self.side, height: Self.side)
        NSColor(white: 0.12, alpha: 1).setFill()
        grid.fill()
        cg.interpolationQuality = .none
        cg.draw(sample.tile, in: grid)
        let hair = 1 / (window?.backingScaleFactor ?? 1)
        let lines = NSBezierPath()
        for i in 1..<Self.count {
            let n = CGFloat(i) * Self.cell
            lines.move(to: CGPoint(x: n, y: grid.minY))
            lines.line(to: CGPoint(x: n, y: grid.maxY))
            lines.move(to: CGPoint(x: 0, y: grid.minY + n))
            lines.line(to: CGPoint(x: grid.maxX, y: grid.minY + n))
        }
        lines.lineWidth = hair
        NSColor.black.withAlphaComponent(0.28).setStroke()
        lines.stroke()
        let center = NSBezierPath(rect: CGRect(x: grid.midX - Self.cell / 2, y: grid.midY - Self.cell / 2,
                                               width: Self.cell, height: Self.cell))
        center.lineWidth = 3
        NSColor.white.setStroke()
        center.stroke()
        center.lineWidth = 2
        selectionColor.setStroke()
        center.stroke()

        let footer = CGRect(x: 0, y: 0, width: Self.side, height: Self.footer)
        NSColor(srgbRed: 0.03, green: 0.09, blue: 0.07, alpha: 0.60).setFill()
        footer.fill()
        let swatch = NSBezierPath(roundedRect: CGRect(x: 9, y: 24, width: 13, height: 13), xRadius: 3, yRadius: 3)
        sample.color.setFill()
        swatch.fill()
        swatch.lineWidth = hair
        NSColor.white.withAlphaComponent(0.7).setStroke()
        swatch.stroke()
        let hexAttributes = SafeDrawingFont.attributes(
            font: SafeDrawingFont.monospacedSystem(ofSize: 13, weight: .semibold),
            foregroundColor: NSColor.white
        )
        (sample.hex as NSString).draw(at: CGPoint(x: 28, y: 22), withAttributes: hexAttributes)
        let coordinates = "(\(sample.column), \(sample.row))" as NSString
        let coordinateAttributes = SafeDrawingFont.attributes(
            font: SafeDrawingFont.monospacedSystem(ofSize: 9.5, weight: .regular),
            foregroundColor: NSColor(white: 0.86, alpha: 1)
        )
        coordinates.draw(at: CGPoint(x: 9, y: 5), withAttributes: coordinateAttributes)
        let hint = (copyFailed ? "按 C 重试" : "按 C 复制色值") as NSString
        let hintStyle = SafeDrawingFont.attributes(
            font: SafeDrawingFont.system(ofSize: 9.5),
            foregroundColor: HandworkStyle.nsInkAccent
        )
        hint.draw(at: CGPoint(x: footer.maxX - 9 - hint.size(withAttributes: hintStyle).width, y: 5), withAttributes: hintStyle)
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.65, dy: 0.65), xRadius: 9.5, yRadius: 9.5)
        edge.lineWidth = 1.3
        selectionColor.setStroke()
        edge.stroke()
    }
}

@MainActor
final class RegionSelector: NSView {
    var onSelect: ((CGRect, RegionAction?) -> Void)?
    var snapshotForSelection: ((CGRect) -> RegionSnapshot?)?
    private(set) var canvas: MarkCanvas?
    private(set) var saving = false
    var translationEnabled: () -> Bool = { true }
    var recordingEnabled: () -> Bool = { true }
    var onCancel: (() -> Void)?
    var onPointerEntered: (() -> Void)?
    var onBeganSelecting: (() -> Void)?
    var onResetSelection: (() -> Void)?
    let backdrop: NSImage?
    let scale: CGFloat
    let direct: Bool
    private var isRecordingRange: Bool { direct && backdrop == nil }
    private var outlineColor: NSColor { isRecordingRange ? recordingSelectionColor : selectionColor }

    private enum Drag {
        case draw
        case windowOrDraw(CGRect)
        case move(CGRect)
        case resize(CGRect, SelectionHandle)
    }
    private(set) var selection = CGRect.zero { didSet { outline.needsDisplay = true; updateDimensions() } }
    private let windowFrames: [CGRect]
    private(set) var hoveredWindow: CGRect? {
        didSet { if oldValue != hoveredWindow { outline.needsDisplay = true; updateDimensions() } }
    }
    private var committedRecordingRange: CGRect?
    private var drag: (start: CGPoint, mode: Drag)?
    private var crossedScreen = false
    private var bar: RegionToolbar?
    private var palette: RegionStylePalette?
    private let outline = CaptureDrawing()
    private let sizeBadge: SelectionSizeBadge
    private var tracking: NSTrackingArea?
    private var loupe: PixelLoupe?
    private var canPickColor: Bool { !direct && backdrop != nil && selection.isEmpty && drag == nil && canvas == nil && !saving }
    lazy var colorPasteboard = NSPasteboard.general
    private static weak var colorNotice: NSPanel?
    private var recognition: Task<Void, Never>?
    private var notice: String? { didSet { if notice != oldValue { updateDimensions() } } }
    var onExtractedText: ((String) -> Void)?
    private var sharing: NSSharingServicePicker?
    private var resizingCrop = false

    init(frame: CGRect, backdrop: NSImage?, scale: CGFloat, direct: Bool, windowFrames: [CGRect] = []) {
        self.backdrop = backdrop
        self.scale = scale
        self.direct = direct
        self.windowFrames = direct ? [] : windowFrames
        sizeBadge = SelectionSizeBadge(recording: direct && backdrop == nil)
        super.init(frame: frame)
        outline.frame = bounds
        outline.autoresizingMask = [.width, .height]
        outline.paint = { [weak self] in self?.drawSelection() }
        addSubview(outline)
        addSubview(sizeBadge)
        let hint = direct || backdrop == nil ? "" : "，按 C 复制色值"
        let selectHint = self.windowFrames.isEmpty ? "拖动框选" : "单击选择窗口或拖动框选"
        setAccessibilityLabel(direct && backdrop == nil ? "录制范围，拖动框选，按退出键取消" : "截取区域，\(selectHint)\(hint)，按退出键取消")
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    private var valid: Bool { selection.width >= 4 && selection.height >= 4 }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard !direct, backdrop != nil, tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !direct, backdrop != nil, let window else { return }
        Self.colorNotice?.close()
        window.acceptsMouseMovedEvents = true
        followPointer()
    }

    func followPointer() {
        guard let window else { return }
        updateLoupe(at: convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private func updateLoupe(at point: CGPoint) {
        guard canPickColor, !bounds.isEmpty,
              point.x >= bounds.minX, point.x < bounds.maxX, point.y >= bounds.minY, point.y <= bounds.maxY else {
            loupe?.hide()
            hoveredWindow = nil
            return
        }
        hoveredWindow = windowFrames.first { $0.contains(point) }
        if loupe == nil {
            guard let image = snapshotForSelection?(bounds)?.image ?? backdrop?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let view = PixelLoupe(source: image) else { return }
            addSubview(view)
            loupe = view
        }
        loupe?.follow(point, in: bounds)
    }

    override func mouseEntered(with event: NSEvent) {
        onPointerEntered?()
        updateLoupe(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseMoved(with event: NSEvent) {
        onPointerEntered?()
        updateLoupe(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseExited(with event: NSEvent) { loupe?.hide(); hoveredWindow = nil }

    private func copyPixel(with event: NSEvent) -> Bool {
        guard canPickColor, event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              event.charactersIgnoringModifiers?.lowercased() == "c" else { return false }
        if loupe?.sample == nil { followPointer() }
        guard let loupe, let sample = loupe.sample else { return false }
        guard case .copied = CaptureTextCopy.write(sample.hex, to: colorPasteboard) else {
            loupe.copyFailed = true
            return true
        }
        let screen = window?.screen
        (onCopiedColor ?? onCancel)?()
        if let screen { Self.showColorNotice(sample, on: screen) }
        return true
    }

    private static func showColorNotice(_ sample: LoupeSample, on screen: NSScreen) {
        let text = "已复制色值 \(sample.hex)"
        let content = NSHostingView(rootView: HStack(spacing: 7) {
            Circle().fill(Color(nsColor: sample.color)).frame(width: 11, height: 11)
                .overlay { Circle().strokeBorder(HandworkStyle.inkAccent.opacity(0.4), lineWidth: 1) }
            Text(text).font(HandworkStyle.rowTitle.monospacedDigit()).foregroundStyle(HandworkStyle.inkAccent)
        }
        .padding(.horizontal, 15).padding(.vertical, 8)
        .background(HandworkStyle.softAccent, in: Capsule())
        .overlay { Capsule().strokeBorder(HandworkStyle.accent.opacity(0.4), lineWidth: HandworkStyle.hairline(screen.backingScaleFactor)) }
        .fixedSize())
        let size = content.fittingSize, safe = screen.visibleFrame
        let frame = CGRect(x: safe.midX - size.width / 2, y: safe.maxY - size.height - 24, width: size.width, height: size.height)
        let panel = NSPanel(contentRect: CaptureGeometry.inside(frame, safe), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = text
        panel.contentView = content
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        colorNotice?.close()
        colorNotice = panel
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        Task {
            try? await Task.sleep(for: .milliseconds(1400))
            guard panel.isVisible else { return }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    panel.animator().alphaValue = 0
                }
            }
            panel.close()
        }
    }

    func setRecordingRange(_ rect: CGRect) {
        guard isRecordingRange, drag == nil else { return }
        committedRecordingRange = rect
        guard selection != rect else { return }
        selection = rect
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        guard valid, drag == nil else { return }
        if canvas == nil { addCursorRect(selection, cursor: .openHand) }
        for handle in SelectionHandle.all {
            let point = handle.point(in: selection)
            let hit = CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)
            addCursorRect(hit.intersection(bounds), cursor: handle.cursor)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        backdrop?.draw(in: bounds)
        // 首帧与桌面一致，只有出现选区后才压暗选区以外的区域。录屏仍使用实时背景。
        if isRecordingRange || (!direct && !selection.isEmpty) {
            let shade = NSBezierPath(rect: bounds)
            if !selection.isEmpty { shade.appendRect(selection) }
            shade.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.52).setFill()
            shade.fill()
        }
    }

    private func drawSelection() {
        if selection.isEmpty, let hoveredWindow {
            let border = NSBezierPath(rect: hoveredWindow.insetBy(dx: 0.75, dy: 0.75))
            outlineColor.setStroke()
            border.lineWidth = 1.5
            border.stroke()
            return
        }
        guard !selection.isEmpty else { return }
        let border = NSBezierPath(rect: selection.insetBy(dx: -0.75, dy: -0.75))
        outlineColor.setStroke()
        border.lineWidth = isRecordingRange ? 1.5 : 2.5
        border.stroke()
        if canvas == nil || canvas?.tool == .select || resizingCrop {
            outlineColor.setFill()
            for handle in SelectionHandle.all {
                let p = handle.point(in: selection)
                NSBezierPath(roundedRect: CGRect(x: p.x-3, y: p.y-3, width: 6, height: 6), xRadius: 1, yRadius: 1).fill()
            }
        }
    }

    private func updateDimensions() {
        let safe = bounds.insetBy(dx: 5, dy: 5)
        let selection = self.selection.isEmpty ? (hoveredWindow ?? .zero) : self.selection
        guard !selection.isEmpty, !safe.isEmpty else { sizeBadge.isHidden = true; return }
        let pixels = CaptureGeometry.pixelRect(selection, displaySize: bounds.size,
            imageSize: CGSize(width: bounds.width * scale, height: bounds.height * scale))
        let dimensions = "\(Int(pixels.width)) × \(Int(pixels.height))"
        sizeBadge.fit(notice ?? (crossedScreen ? "选区限于当前显示器" : dimensions), maxWidth: safe.width)
        let size = sizeBadge.frame.size
        let x = min(max(safe.minX, selection.minX + 4), safe.maxX - size.width)
        let controls = [bar?.frame, palette?.frame].compactMap { $0 }
        let inside = CGRect(x: x, y: selection.maxY - size.height - 6, width: size.width, height: size.height)
        let positions = [selection.maxY + 6, inside.minY] + controls.flatMap { [$0.minY - size.height - 4, $0.maxY + 4] }
        let frame = positions.lazy.map { CGRect(origin: CGPoint(x: x, y: $0), size: size) }.first { rect in
            safe.contains(rect) && !controls.contains(where: { $0.intersects(rect) })
        } ?? CaptureGeometry.inside(inside, safe)
        sizeBadge.setFrameOrigin(backingAlignedRect(frame, options: .alignAllEdgesNearest).origin)
        sizeBadge.isHidden = false
    }

    private func nearestHandle(to point: CGPoint) -> SelectionHandle? {
        var closest: SelectionHandle?
        var distance: CGFloat = 8
        for handle in SelectionHandle.all {
            let center = handle.point(in: selection)
            let candidate = hypot(center.x - point.x, center.y - point.y)
            if candidate <= distance { closest = handle; distance = candidate }
        }
        return closest
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let hit, let canvas, hit === canvas || hit === self else { return hit }
        let p = convert(point, from: superview)
        if valid, nearestHandle(to: p) != nil { return self }
        return hit
    }

    override func mouseDown(with event: NSEvent) {
        loupe?.hide()
        let point = convert(event.locationInWindow, from: nil)
        let candidate = selection.isEmpty ? windowFrames.first { $0.contains(point) } : nil
        onBeganSelecting?()
        if let canvas {
            guard let handle = nearestHandle(to: point) else { return }
            canvas.finishText()
            removeToolbar()
            resizingCrop = true
            drag = (point, .resize(selection, handle))
            needsDisplay = true
            return
        }
        if valid, event.clickCount == 2, selection.contains(convert(event.locationInWindow, from: nil)) {
            onSelect?(selection, direct ? nil : .copy)
            return
        }
        removeToolbar()
        crossedScreen = false
        if valid, let handle = nearestHandle(to: point) {
            drag = (point, .resize(selection, handle))
        } else if valid, selection.contains(point) {
            drag = (point, .move(selection))
        } else if let candidate {
            hoveredWindow = candidate
            drag = (point, .windowOrDraw(candidate))
        } else {
            hoveredWindow = nil
            drag = (point, .draw)
            selection = .zero
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let point = convert(event.locationInWindow, from: nil)
        let end = CGPoint(x: max(bounds.minX, min(bounds.maxX, point.x)),
                          y: max(bounds.minY, min(bounds.maxY, point.y)))
        crossedScreen = end != point
        let delta = CGPoint(x: end.x - drag.start.x, y: end.y - drag.start.y)
        switch drag.mode {
        case .windowOrDraw:
            guard hypot(point.x - drag.start.x, point.y - drag.start.y) >= 4 else { return }
            self.drag = (drag.start, .draw)
            hoveredWindow = nil
            fallthrough
        case .draw: selection = CaptureGeometry.box(drag.start, end).intersection(bounds)
        case .move(let box):
            selection = CaptureGeometry.inside(box.offsetBy(dx: delta.x, dy: delta.y), bounds)
        case .resize(let box, let handle):
            selection = handle.resized(box, by: delta, within: bounds)
        }
        if let canvas {
            canvas.previewCrop = selection.offsetBy(dx: -canvas.frame.minX, dy: -canvas.frame.minY)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        mouseDragged(with: event)
        if case .windowOrDraw(let frame) = drag?.mode {
            selection = frame
            hoveredWindow = nil
            needsDisplay = true
        }
        drag = nil
        resizingCrop = false
        if let canvas {
            if valid, let snapshot = snapshotForSelection?(selection) {
                canvas.recrop(snapshot)
                canvas.frame = selection
            } else { selection = canvas.frame }
            canvas.previewCrop = nil
        }
        window?.invalidateCursorRects(for: self)
        guard valid else {
            onResetSelection?()
            if let committedRecordingRange { setRecordingRange(committedRecordingRange) }
            if !direct, backdrop != nil {
                selection = .zero
                updateLoupe(at: convert(event.locationInWindow, from: nil))
            }
            return
        }
        if direct { onSelect?(selection, nil) } else { showToolbar() }
    }

    private func showToolbar() {
        let safe = bounds.insetBy(dx: 5, dy: 5)
        let panel = bar ?? RegionToolbar(translate: translationEnabled(), record: recordingEnabled(), availableWidth: safe.width,
                                         target: self, action: #selector(choose(_:)))
        panel.hideHoverTip()
        if bar == nil { addSubview(panel); bar = panel }
        palette?.removeFromSuperview()
        palette = nil
        if let canvas, canvas.paletteTool != nil {
            let options = RegionStylePalette(canvas: canvas, availableWidth: safe.width) { [weak self] in self?.applyStyle($0) }
            addSubview(options); palette = options
        }
        // 选择工具栏的摆放方向前先为两行控件留位，以免选中工具时主控件移位。
        let gap: CGFloat = 12, rowGap: CGFloat = 4
        let height = panel.frame.height, width = panel.frame.width
        let total = height + rowGap + RegionStylePalette.height
        let below = selection.minY - safe.minY - gap
        let above = safe.maxY - selection.maxY - gap
        let outsideBelow = below >= total || (above < total && below >= height && below >= above)
        let outsideAbove = !outsideBelow && above >= height
        let y: CGFloat
        if outsideBelow { y = selection.minY - gap - height }
        else if outsideAbove { y = selection.maxY + gap }
        else { y = below >= above ? safe.minY : safe.maxY - height }
        let rect = CGRect(x: selection.maxX - width, y: y, width: width, height: height)
        panel.setFrameOrigin(CaptureGeometry.inside(rect, safe).origin)
        if let palette, let active = panel.subviews.compactMap({ $0 as? RegionToolButton }).first(where: { $0.item.tool == canvas?.tool }) {
            let center = panel.frame.minX + active.frame.midX
            let minX = max(panel.frame.minX, min(center - palette.frame.width/2, panel.frame.maxX - palette.frame.width))
            let down = panel.frame.minY - rowGap - palette.frame.height
            let up = panel.frame.maxY + rowGap
            let useAbove = down < safe.minY || (outsideAbove && up + palette.frame.height <= safe.maxY)
            var options = CaptureGeometry.inside(CGRect(x: minX, y: useAbove ? up : down,
                width: palette.frame.width, height: palette.frame.height), safe)
            if !outsideBelow && !outsideAbove {
                // 小窗口里主栏已盖住选区时，尽量借用另一侧的空隙，留出中间的绘图区。
                let edge = options.offsetBy(dx: 0, dy: useAbove ? safe.maxY - options.maxY : safe.minY - options.minY)
                if edge.intersection(selection).height < options.intersection(selection).height { options = edge }
            }
            palette.setFrameOrigin(options.origin)
        }
        refreshControls()
        outline.needsDisplay = true
        updateDimensions()
    }

    private func refreshControls() {
        for case let button as RegionToolButton in bar?.subviews ?? [] { button.update(canvas: canvas) }
        if let canvas { palette?.update(canvas) }
    }
    private func marksChanged() {
        cancelRecognition()
        if bar != nil, canvas?.paletteTool != palette?.tool { showToolbar() }
        else { refreshControls() }
    }

    @objc private func choose(_ button: RegionToolButton) {
        guard !saving else { return }
        cancelRecognition()
        let action = button.item
        if let tool = action.tool {
            if canvas == nil {
                guard let snapshot = snapshotForSelection?(selection) else { NSSound.beep(); return }
                let view = MarkCanvas(snapshot, inline: true)
                view.frame = selection
                addSubview(view, positioned: .below, relativeTo: outline)
                canvas = view
                view.onChange = { [weak self] in self?.marksChanged() }
            }
            canvas?.finishText()
            canvas?.tool = tool
            window?.makeFirstResponder(canvas)
            showToolbar()
            return
        }
        switch action {
        case .undo: canvas?.undoMark()
        case .redo: canvas?.redoMark()
        case .save: saveImage()
        case .extract: recognizeText(redact: false)
        case .share:
            guard let image = finalImage() else { return }
            let picker = NSSharingServicePicker(items: [NSImage(cgImage: image, size: selection.size)])
            sharing = picker
            picker.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        case .cancel: onCancel?()
        case .redraw: resetSelection()
        default: onSelect?(selection, action)
        }
    }

    private func applyStyle(_ choice: RegionStyleChoice) {
        guard let canvas, !saving else { return }
        choice.apply(to: canvas) { recognizeText(redact: true) }
        palette?.update(canvas)
    }

    private func cancelRecognition() { recognition?.cancel(); recognition = nil; notice = nil }

    private func recognizeText(redact: Bool) {
        cancelRecognition()
        guard let image = finalImage() else { return }
        notice = "正在识别文字…"
        recognition = Task { [weak self] in
            do {
                let lines = try await CaptureOCR.lines(image)
                guard !Task.isCancelled, let self, window != nil else { return }
                if redact {
                    let regions = CaptureOCR.sensitiveRegions(in: lines, size: selection.size)
                    canvas?.redactRegions(regions)
                    notice = regions.isEmpty ? "未识别到手机号、邮箱或证件号码" : nil
                } else {
                    let text = CaptureOCR.paragraphs(lines).map(\.text).joined(separator: "\n")
                    if text.isEmpty { notice = "未识别到文字" }
                    else { notice = nil; onExtractedText?(text) }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.notice = "文字识别失败，可重试"
            }
        }
    }

    func finalImage(in region: CGRect? = nil) -> CGImage? {
        if let canvas { return canvas.flattened() }
        return snapshotForSelection?(region ?? selection)?.image
    }

    func showError(_ message: String) {
        notice = message
        NSSound.beep()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { cancelRecognition() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func saveImage() {
        guard !saving, let window, window.attachedSheet == nil else { return }
        guard let image = finalImage() else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let naming = CaptureSaveName(panel: panel)
        let revision = canvas?.marks
        saving = true
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            guard response == .OK, let url = panel.url else { self.saving = false; return }
            Task {
                do {
                    let saved = try await CapturePNG.write(image, to: url, automaticStem: naming.automaticStem(for: url))
                    self.saving = false
                    if self.window === window, self.canvas?.marks == revision { self.onSaved?(saved) }
                } catch {
                    self.saving = false
                    if self.window === window { _ = await NSAlert(error: error).beginSheetModal(for: window) }
                }
            }
        }
    }
    var onSaved: ((URL) -> Void)?
    var onCopiedColor: (() -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if copyPixel(with: event) { return true }
        guard valid, !direct, !saving, window?.attachedSheet == nil,
              !(window?.firstResponder is NSTextView) else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (event.keyCode, mods) {
        case (6, [.command]): canvas?.undoMark()
        case (6, [.command, .shift]): canvas?.redoMark()
        case (1, [.command]): saveImage()
        case (8, [.command]): onSelect?(selection, .copy)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
    private func removeToolbar() {
        cancelRecognition()
        palette?.removeFromSuperview(); palette = nil
        bar?.removeFromSuperview()
        bar = nil
        updateDimensions()
    }
    private func resetSelection() {
        canvas?.finishText()
        canvas?.removeFromSuperview()
        canvas = nil
        window?.makeFirstResponder(self)
        selection = .zero
        drag = nil
        crossedScreen = false
        removeToolbar()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        onResetSelection?()
        followPointer()
    }
    func escape() { guard !saving else { return }; if selection.isEmpty || isRecordingRange { onCancel?() } else { resetSelection() } }
    override func keyDown(with event: NSEvent) {
        guard !saving else { return }
        if copyPixel(with: event) { return }
        switch event.keyCode {
        case 53: escape()
        case 36 where valid, 76 where valid: onSelect?(selection, direct ? nil : .copy)
        default: super.keyDown(with: event)
        }
    }
}
