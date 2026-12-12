import AppKit

enum AnnotationTool: String, CaseIterable {
    case select = "选择", box = "矩形", oval = "椭圆", stamp = "表情", arrow = "箭头"
    case pen = "画笔", highlighter = "高亮", redact = "马赛克", text = "文字"
    case counter = "序号"

    var isShape: Bool { self == .box || self == .oval }
    var isFreehand: Bool { self == .pen || self == .highlighter || self == .redact }
    var usesSizeLabels: Bool { self == .text || self == .stamp || self == .counter || self == .highlighter }
}

struct AnnotationStyle {
    static let colors: [(String, NSColor)] = [
        ("蓝色", NSColor(srgbRed: 0.04, green: 0.68, blue: 1, alpha: 1)),
        ("绿色", NSColor(srgbRed: 0.57, green: 0.82, blue: 0, alpha: 1)),
        ("黄色", NSColor(srgbRed: 1, green: 0.76, blue: 0, alpha: 1)),
        ("深灰", NSColor(white: 0.29, alpha: 1)), ("白色", .white),
        ("红色", NSColor(srgbRed: 0.98, green: 0.31, blue: 0.33, alpha: 1))
    ]
    static let textBackgrounds: [(String, NSColor?)] = [
        ("白色", NSColor(white: 1, alpha: 0.92)),
        ("深灰", NSColor(white: 0.16, alpha: 0.92)),
        ("淡黄", NSColor(srgbRed: 1, green: 0.94, blue: 0.69, alpha: 0.94)),
        ("浅蓝", NSColor(srgbRed: 0.81, green: 0.92, blue: 1, alpha: 0.94)),
        ("柔红", NSColor(srgbRed: 1, green: 0.84, blue: 0.85, alpha: 0.94)),
        ("浅绿", NSColor(srgbRed: 0.83, green: 0.95, blue: 0.83, alpha: 0.94)),
        ("无背景", nil)
    ]
    static let widths: [CGFloat] = [2, 4, 6]
    static let stamps = ["😀", "👍", "❤️", "⭐️", "❓", "✅"]
    var color: NSColor = colors[5].1
    var width: CGFloat = widths[1]
    var filled = false
    var textBackground: NSColor? = textBackgrounds[0].1
}

private enum AnnotationPreferences {
    static let colorIndex = "capture.annotation.colorIndex"
    static let widthIndex = "capture.annotation.widthIndex"
    static let filled = "capture.annotation.filled"
    static let textBackgroundIndex = "capture.annotation.textBackgroundIndex"

    static func styles(from defaults: UserDefaults) -> [AnnotationTool: AnnotationStyle] {
        let colors = AnnotationStyle.colors, widths = AnnotationStyle.widths
        let color = (defaults.object(forKey: colorIndex) as? Int).flatMap { colors.indices.contains($0) ? colors[$0].1 : nil }
        let width = (defaults.object(forKey: widthIndex) as? Int).flatMap { widths.indices.contains($0) ? widths[$0] : nil }
        let fillShapes = defaults.object(forKey: filled) as? Bool ?? false
        let background = defaults.integer(forKey: textBackgroundIndex)
        return Dictionary(uniqueKeysWithValues: AnnotationTool.allCases.map { tool in
            var style = AnnotationStyle()
            if let color { style.color = color }
            else if tool == .arrow { style.color = colors[0].1 }
            else if tool == .highlighter { style.color = colors[2].1 }
            if let width { style.width = width }
            style.filled = tool.isShape && fillShapes
            if tool == .text, AnnotationStyle.textBackgrounds.indices.contains(background) {
                style.textBackground = AnnotationStyle.textBackgrounds[background].1
            }
            return (tool, style)
        })
    }
}

struct CaptureMark: Equatable {
    private static let linearRGB = NSColorSpace(cgColorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!)!
    let id: UUID
    var tool: AnnotationTool
    var a, b: CGPoint
    var text = ""
    var color: NSColor = AnnotationStyle.colors[5].1
    var backgroundColor: NSColor? = nil
    var width: CGFloat = 4
    var filled = false
    var points: [CGPoint] = []
    var number: Int?

    var rect: CGRect {
        if tool == .counter {
            let radius = 7 + width * 1.75
            return CGRect(x: a.x - radius, y: a.y - radius, width: radius * 2, height: radius * 2)
        }
        guard let first = points.first else { return CaptureGeometry.box(a, b) }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    var font: NSFont {
        let size = tool == .stamp ? max(18, width * 8) : max(12, width * 4.5)
        return SafeDrawingFont.system(ofSize: size) ?? .systemFont(ofSize: size)
    }
    var textAttributes: [NSAttributedString.Key: Any] {
        let size = tool == .stamp ? max(18, width * 8) : max(12, width * 4.5)
        return SafeDrawingFont.attributes(font: SafeDrawingFont.system(ofSize: size), foregroundColor: color)
    }
    var style: AnnotationStyle { AnnotationStyle(color: color, width: width, filled: filled, textBackground: backgroundColor) }
    var brushDiameter: CGFloat {
        switch tool {
        case .highlighter: return width * 5
        case .redact: return width * 7
        default: return width
        }
    }

    func drawCounter() {
        guard let number else { return }
        let badge = NSBezierPath(ovalIn: rect)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
        shadow.shadowOffset = CGSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2.5
        shadow.set()
        color.setFill()
        badge.fill()
        NSGraphicsContext.restoreGraphicsState()

        let ringWidth: CGFloat = 1.5
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: ringWidth / 2, dy: ringWidth / 2))
        ring.lineWidth = ringWidth
        NSColor.white.setStroke()
        ring.stroke()

        // 用线性亮度选择对比度较高的字色，浅色徽章上的数字也能看清。
        let luminance = color.usingColorSpace(Self.linearRGB).map {
            0.2126 * $0.redComponent + 0.7152 * $0.greenComponent + 0.0722 * $0.blueComponent
        } ?? 0
        let ink: NSColor = luminance > 0.179 ? .black : .white
        let digits = String(number) as NSString
        var font = SafeDrawingFont.monospacedDigitSystem(ofSize: rect.height * 0.55, weight: .bold)
        let naturalWidth = digits.size(withAttributes: SafeDrawingFont.attributes(font: font)).width
        let available = rect.width * 0.76
        if let currentFont = font, naturalWidth > available, naturalWidth > 0 {
            font = SafeDrawingFont.monospacedDigitSystem(ofSize: currentFont.pointSize * available / naturalWidth, weight: .bold)
        }
        let attributes = SafeDrawingFont.attributes(font: font, foregroundColor: ink)
        let size = digits.size(withAttributes: attributes)
        digits.draw(at: CGPoint(x: a.x - size.width / 2, y: a.y - size.height / 2), withAttributes: attributes)
    }

    func strokePath() -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        var prior = first
        for point in points.dropFirst() {
            path.addQuadCurve(to: CGPoint(x: (prior.x + point.x) / 2, y: (prior.y + point.y) / 2), control: prior)
            prior = point
        }
        path.addLine(to: prior)
        return path
    }

    func brushOutline(diameter: CGFloat) -> CGPath {
        if let first = points.first, points.count == 1 {
            return CGPath(ellipseIn: CGRect(x: first.x - diameter / 2, y: first.y - diameter / 2,
                                            width: diameter, height: diameter), transform: nil)
        }
        return strokePath().copy(strokingWithWidth: diameter, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }

    func arrowPath() -> NSBezierPath {
        let path = NSBezierPath()
        let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
        guard length > 0 else { return path }
        let head = min(length * 0.45, width * 5 + length * 0.025)
        let wing = min(head * 0.48, width * 2.65)
        let shaft = wing * 0.40, tail = min(0.45, shaft)
        func point(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (along * dx - across * dy) / length, y: a.y + (along * dy + across * dx) / length)
        }
        path.move(to: point(0, -tail))
        for corner in [point(length - head, -shaft), point(length - head, -wing), b,
                       point(length - head, wing), point(length - head, shaft), point(0, tail)] { path.line(to: corner) }
        path.close()
        return path
    }

    func hits(_ point: CGPoint, tolerance: CGFloat, interior: Bool) -> Bool {
        if !points.isEmpty { return brushOutline(diameter: brushDiameter + tolerance * 2).contains(point) }
        switch tool {
        case .counter: return hypot(point.x - a.x, point.y - a.y) <= rect.width / 2 + tolerance
        case .arrow:
            let path = arrowPath().cgPath
            return path.contains(point) || path.copy(strokingWithWidth: tolerance * 2, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(point)
        case .box, .oval:
            let path = tool == .oval ? NSBezierPath(ovalIn: rect) : NSBezierPath(rect: rect)
            return ((filled || interior) && path.contains(point)) ||
                path.cgPath.copy(strokingWithWidth: width + tolerance * 2, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(point)
        default: return rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    mutating func move(dx: CGFloat, dy: CGFloat) {
        a.x += dx; b.x += dx; a.y += dy; b.y += dy
        for i in points.indices { points[i].x += dx; points[i].y += dy }
    }
}

/// 编辑和导出都用同一套 TextKit 行片段，缩放画布时仍以原图坐标排字。
private struct AnnotationTextLayout {
    static let inset = CGSize(width: 3, height: 2)
    static let caretSpace: CGFloat = 2
    let storage: NSTextStorage
    let manager = NSLayoutManager()
    let container: NSTextContainer

    static func lineWidth(_ boxWidth: CGFloat) -> CGFloat {
        max(1, boxWidth - inset.width * 2 - caretSpace)
    }

    init(_ text: String, mark: CaptureMark, maxWidth: CGFloat) {
        storage = NSTextStorage(string: text, attributes: mark.textAttributes)
        container = NSTextContainer(size: CGSize(width: Self.lineWidth(maxWidth), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)
    }

    func size(font: NSFont) -> CGSize {
        let used = manager.usedRect(for: container)
        let height = max(used.maxY, manager.extraLineFragmentRect.maxY, manager.defaultLineHeight(for: font))
        return CGSize(width: ceil(used.width) + 2 * Self.inset.width + Self.caretSpace,
                      height: ceil(height) + 2 * Self.inset.height)
    }

    func draw(in rect: CGRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        NSGraphicsContext.saveGraphicsState()
        cg.clip(to: rect)
        cg.translateBy(x: rect.minX + Self.inset.width, y: rect.maxY - Self.inset.height)
        cg.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: container), at: .zero)
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
private final class AnnotationTextEditor: NSTextView {
    var contentDidChange: (() -> Void)?
    var backgrounds: [NSColor?] = []
    var backgroundIndex = 0
    var canRedoBackground: Bool { backgroundIndex + 1 < backgrounds.count }
    override func didChangeText() {
        super.didChangeText()
        contentDidChange?()
    }
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        contentDidChange?()
    }
}

@MainActor
final class MarkCanvas: NSView, NSTextViewDelegate {
    private(set) var snapshot: RegionSnapshot
    var previewCrop: CGRect? { didSet { needsDisplay = true } }
    var tool = AnnotationTool.box {
        didSet {
            if tool != oldValue, tool != .select, !(tool == .text && selectedMark?.tool == .text) { chosen = nil }
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }
    private let defaults: UserDefaults
    private var styles: [AnnotationTool: AnnotationStyle]
    var style: AnnotationStyle { selectedMark?.style ?? styles[tool] ?? AnnotationStyle() }
    var paletteTool: AnnotationTool? {
        if tool != .select { return tool }
        return selectedMark?.tool == .text ? .text : nil
    }
    var stamp = AnnotationStyle.stamps[0]
    private(set) var marks = [CaptureMark]()
    private var past = [[CaptureMark]](), future = [[CaptureMark]]()
    private var chosen: UUID?
    private var before = [CaptureMark]()
    private enum Gesture {
        case draw, move, resize(SelectionHandle), endpoint(first: Bool)
        var isDrawing: Bool { if case .draw = self { return true }; return false }
        var cursor: NSCursor {
            switch self {
            case .move: return .closedHand
            case .resize(let handle): return handle.cursor
            case .draw, .endpoint: return .crosshair
            }
        }
    }
    private var drag: (start: CGPoint, gesture: Gesture)?
    private var textEditor: AnnotationTextEditor?
    var isEditingText: Bool { textEditor != nil }
    var editingLocked = false
    var onBeginEdit: (() -> Void)?
    var onChange: (() -> Void)?
    private var redactionTask: Task<Void, Never>?
    var isRedacting: Bool { redactionTask != nil }
    var hasPendingChanges: Bool { !marks.isEmpty || isEditingText || isRedacting }
    var recognizeLines: (CGImage) async throws -> [OCRBlock] = CaptureOCR.lines
    private lazy var original = NSImage(cgImage: snapshot.image, size: snapshot.frame.size)
    private let inline: Bool
    private var mosaicTiles = [CGFloat: CGImage]()
    private var sourceBounds: CGRect { CGRect(origin: .zero, size: snapshot.frame.size) }

    init(_ snapshot: RegionSnapshot, inline: Bool = false, defaults: UserDefaults = .standard) {
        self.snapshot = snapshot
        self.inline = inline
        self.defaults = defaults
        styles = AnnotationPreferences.styles(from: defaults)
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .cursorUpdate],
                                       owner: self, userInfo: nil))
        setAccessibilityRole(.group)
        setAccessibilityLabel("标注画布")
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }
    var canUndo: Bool { (textEditor?.backgroundIndex ?? 0) > 0 || !past.isEmpty }
    var canRedo: Bool {
        if let editor = textEditor, editor.backgrounds.count > 1 { return editor.canRedoBackground }
        return !future.isEmpty
    }
    private var imageBox: CGRect {
        if inline { return bounds }
        let outer = bounds.insetBy(dx: 12, dy: 12)
        let scale = min(outer.width / sourceBounds.width, outer.height / sourceBounds.height)
        let w = max(1, sourceBounds.width * scale), h = max(1, sourceBounds.height * scale)
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }
    private var zoom: CGFloat { imageBox.width / sourceBounds.width }
    override func resetCursorRects() {
        super.resetCursorRects()
        if let window, window.isKeyWindow { updateCursor(at: window.mouseLocationOutsideOfEventStream) }
    }
    override func cursorUpdate(with event: NSEvent) { updateCursor(at: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { updateCursor(at: event.locationInWindow) }
    private func updateCursor(at windowPoint: CGPoint) {
        if let drag { drag.gesture.cursor.set(); return }
        // 工具栏、裁剪手柄和文字编辑器与画布可能重叠，光标交给实际命中的视图。
        guard let root = window?.contentView,
              root.hitTest(root.superview?.convert(windowPoint, from: nil) ?? windowPoint) === self else { return }
        let point = convert(windowPoint, from: nil)
        guard imageBox.contains(point) else { NSCursor.arrow.set(); return }
        let p = local(point)
        if let gesture = editingGesture(at: p) { gesture.cursor.set() }
        else if pickableMark(at: p) != nil { NSCursor.openHand.set() }
        else {
            let cursor: NSCursor = tool == .text ? .iBeam : (tool == .select ? .arrow : .crosshair)
            cursor.set()
        }
    }
    private func local(_ p: CGPoint) -> CGPoint {
        return CGPoint(x: max(0, min(sourceBounds.width, (p.x - imageBox.minX) / zoom)),
                       y: max(0, min(sourceBounds.height, (p.y - imageBox.minY) / zoom)))
    }

    private func mosaic(blockSize: CGFloat) -> CGImage? {
        if let cached = mosaicTiles[blockSize] { return cached }
        let w = max(1, Int(ceil(sourceBounds.width / blockSize))), h = max(1, Int(ceil(sourceBounds.height / blockSize)))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(snapshot.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let grid = context.makeImage()
        mosaicTiles[blockSize] = grid
        return grid
    }

    private func drawImage(editing: Bool) {
        NSBezierPath(rect: sourceBounds).addClip()
        original.draw(in: sourceBounds)
        for mark in marks {
            mark.color.set()
            switch mark.tool {
            case .box, .oval:
                let path = mark.tool == .box ? NSBezierPath(rect: mark.rect) : NSBezierPath(ovalIn: mark.rect)
                path.lineWidth = mark.width
                path.lineJoinStyle = .round
                if mark.filled { path.fill() } else { path.stroke() }
            case .arrow: mark.arrowPath().fill()
            case .pen: NSBezierPath(cgPath: mark.brushOutline(diameter: mark.width)).fill()
            case .highlighter:
                guard let cg = NSGraphicsContext.current?.cgContext else { continue }
                cg.saveGState()
                // 整笔只着色一次，回折处不会积墨。白色正片叠底没有色差，改用半透明白墨。
                cg.setBlendMode(mark.color == .white ? .normal : .multiply)
                cg.setAlpha(0.36)
                cg.addPath(mark.brushOutline(diameter: mark.brushDiameter))
                cg.fillPath()
                cg.restoreGState()
            case .counter: mark.drawCounter()
            case .text, .stamp:
                if mark.tool == .text, let background = mark.backgroundColor {
                    background.setFill()
                    NSBezierPath(roundedRect: mark.rect, xRadius: 4, yRadius: 4).fill()
                }
                if editing && textEditor != nil && chosen == mark.id { continue }
                AnnotationTextLayout(mark.text, mark: mark, maxWidth: mark.rect.width).draw(in: mark.rect)
            case .redact:
                NSGraphicsContext.saveGraphicsState()
                let mask = mark.points.isEmpty ? NSBezierPath(rect: mark.rect) : NSBezierPath(cgPath: mark.brushOutline(diameter: mark.brushDiameter))
                mask.addClip()
                if let grid = mosaic(blockSize: max(5, mark.width * 2.5)), let cg = NSGraphicsContext.current?.cgContext {
                    cg.interpolationQuality = .none
                    cg.draw(grid, in: sourceBounds)
                } else { NSColor.black.setFill(); mask.fill() }
                NSGraphicsContext.restoreGraphicsState()
            case .select: break
            }
        }
        if editing, textEditor == nil, let mark = selectedMark, showsHandles(mark), drag?.gesture.isDrawing != true { drawHandles(mark) }
    }

    private var selectedMark: CaptureMark? { marks.first { $0.id == chosen } }
    private func showsHandles(_ mark: CaptureMark) -> Bool {
        tool == .select || mark.tool.isShape || mark.tool == .text || mark.tool == .stamp
    }
    private func handles(_ mark: CaptureMark) -> [SelectionHandle] {
        if mark.tool.isShape { return SelectionHandle.all }
        if mark.tool == .text || mark.tool == .stamp { return SelectionHandle.all.filter { $0.x != 0 && $0.y != 0 } }
        return []
    }
    private func drawHandles(_ mark: CaptureMark) {
        let handles = handles(mark)
        let selection = mark.tool == .highlighter ? mark.brushOutline(diameter: mark.brushDiameter).boundingBoxOfPath : mark.rect
        let outline = NSBezierPath(rect: selection)
        NSColor(white: 0.62, alpha: 1).setStroke()
        outline.lineWidth = 0.85 / zoom
        outline.setLineDash([4 / zoom, 2 / zoom], count: 2, phase: 0)
        if mark.tool != .arrow { outline.stroke() }
        let points = mark.tool == .arrow ? [mark.a, mark.b] : handles.map { $0.point(in: mark.rect) }
        for point in points {
            let r = 3.5 / zoom
            let dot = NSBezierPath(ovalIn: CGRect(x: point.x-r, y: point.y-r, width: 2*r, height: 2*r))
            NSColor.white.setFill(); dot.fill()
            dot.lineWidth = 1.3 / zoom; dot.stroke()
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        if let previewCrop { NSBezierPath(rect: previewCrop).addClip() }
        let transform = NSAffineTransform()
        transform.translateX(by: imageBox.minX, yBy: imageBox.minY)
        transform.scale(by: zoom)
        transform.concat()
        drawImage(editing: true)
        NSGraphicsContext.restoreGraphicsState()
    }

    func recrop(_ next: RegionSnapshot) {
        let dx = snapshot.frame.minX - next.frame.minX, dy = snapshot.frame.minY - next.frame.minY
        func translated(_ marks: [CaptureMark]) -> [CaptureMark] {
            marks.map { mark in
                var moved = mark
                moved.move(dx: dx, dy: dy)
                return moved
            }
        }
        if dx != 0 || dy != 0 {
            marks = translated(marks); past = past.map(translated); future = future.map(translated)
        }
        snapshot = next
        original = NSImage(cgImage: next.image, size: next.frame.size)
        mosaicTiles.removeAll()
        chosen = nil; needsDisplay = true
    }

    func flattened() -> CGImage? {
        guard !isRedacting else { return nil }
        finishText()
        if marks.isEmpty { return snapshot.image }
        let w = snapshot.image.width, h = snapshot.image.height
        guard let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        cg.scaleBy(x: CGFloat(w) / sourceBounds.width, y: CGFloat(h) / sourceBounds.height)
        drawImage(editing: false)
        NSGraphicsContext.restoreGraphicsState()
        return cg.makeImage()
    }

    private func remember(_ old: [CaptureMark]) {
        if marks != old {
            past.append(old)
            if past.count > 100 { past.removeFirst() }
            future.removeAll()
        }
    }
    private func commit(_ old: [CaptureMark]) {
        remember(old)
        marksChanged()
    }
    private func marksChanged() {
        window?.invalidateCursorRects(for: self)
        needsDisplay = true; onChange?()
    }
    private func restore(_ saved: [CaptureMark]) {
        marks = saved
        if selectedMark?.tool != .text { chosen = nil }
        marksChanged()
    }
    func undoMark() {
        if stepDraftBackground(by: -1) { return }
        finishText()
        guard let last = past.popLast() else { return }
        future.append(marks); restore(last)
    }
    func redoMark() {
        if stepDraftBackground(by: 1) { return }
        finishText()
        guard let next = future.popLast() else { return }
        past.append(marks); restore(next)
    }
    func changeStyle(textBackground: NSColor?) {
        styles[.text, default: AnnotationStyle()].textBackground = textBackground
        if let index = AnnotationStyle.textBackgrounds.firstIndex(where: { $0.1 == textBackground }) {
            defaults.set(index, forKey: AnnotationPreferences.textBackgroundIndex)
        }
        guard let i = marks.firstIndex(where: { $0.id == chosen && $0.tool == .text }),
              marks[i].backgroundColor != textBackground else { return }
        let old = marks
        marks[i].backgroundColor = textBackground
        if let editor = textEditor {
            editor.backgrounds.removeSubrange((editor.backgroundIndex + 1)...)
            editor.backgrounds.append(textBackground)
            editor.backgroundIndex += 1
            marksChanged()
        } else { commit(old) }
    }
    private func stepDraftBackground(by step: Int) -> Bool {
        guard let editor = textEditor, editor.backgrounds.indices.contains(editor.backgroundIndex + step),
              let i = marks.firstIndex(where: { $0.id == chosen }) else { return false }
        editor.backgroundIndex += step
        marks[i].backgroundColor = editor.backgrounds[editor.backgroundIndex]
        marksChanged()
        return true
    }
    func changeStyle(color: NSColor? = nil, width: CGFloat? = nil, filled: Bool? = nil) {
        var value = style
        if let color {
            value.color = color
            if let index = AnnotationStyle.colors.firstIndex(where: { $0.1 == color }) {
                defaults.set(index, forKey: AnnotationPreferences.colorIndex)
            }
        }
        if let width {
            value.width = width
            if let index = AnnotationStyle.widths.firstIndex(of: width) {
                defaults.set(index, forKey: AnnotationPreferences.widthIndex)
            }
        }
        if let filled {
            value.filled = filled
            defaults.set(filled, forKey: AnnotationPreferences.filled)
        }
        styles[selectedMark?.tool ?? tool] = value
        guard let i = marks.firstIndex(where: { $0.id == chosen }),
              tool == .select || marks[i].tool == tool else { return }
        let old = marks
        if let color { marks[i].color = color }
        if let width { marks[i].width = width }
        if let filled { marks[i].filled = filled }
        if marks[i].tool == .text || marks[i].tool == .stamp {
            if let editor = textEditor {
                editor.font = marks[i].font
                editor.textColor = marks[i].color
                editor.typingAttributes = marks[i].textAttributes
            }
            fitText(at: i, string: textEditor?.string ?? marks[i].text)
        }
        if textEditor == nil { commit(old) } else { needsDisplay = true }
    }

    private func editingGesture(at point: CGPoint) -> Gesture? {
        guard let mark = selectedMark, showsHandles(mark) else { return nil }
        func near(_ p: CGPoint) -> Bool { hypot(p.x - point.x, p.y - point.y) <= 6 / zoom }
        if mark.tool == .arrow {
            if near(mark.a) { return .endpoint(first: true) }
            if near(mark.b) { return .endpoint(first: false) }
        }
        if let handle = handles(mark).first(where: { near($0.point(in: mark.rect)) }) { return .resize(handle) }
        return nil
    }

    private func pickableMark(at point: CGPoint) -> CaptureMark? {
        guard tool == .select || tool.isShape || tool == .text || tool == .stamp else { return nil }
        return marks.last {
            (tool == .select || $0.tool == tool) && $0.hits(point, tolerance: 3 / zoom, interior: tool == .select || $0.id == chosen)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard !editingLocked, !isRedacting else { return }
        defer { updateCursor(at: event.locationInWindow) }
        finishText()
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        guard imageBox.contains(point) else { return }
        // 取字结果在第一笔落下时就已经过期，不能等到松开鼠标或文字定稿。
        onBeginEdit?()
        let p = local(point)
        before = marks
        if let gesture = editingGesture(at: p) { drag = (p, gesture); return }
        if let mark = pickableMark(at: p) {
            chosen = mark.id
            if tool != .select { styles[tool] = mark.style }
            onChange?()
            if mark.tool == .text, event.clickCount == 2 { editText(mark) }
            else { drag = (p, .move) }
        } else if tool == .select { chosen = nil; onChange?() }
        else {
            let style = self.style
            var mark = CaptureMark(id: UUID(), tool: tool, a: p, b: p, color: style.color,
                backgroundColor: tool == .text ? style.textBackground : nil, width: style.width, filled: style.filled)
            if tool.isFreehand { mark.points = [p] }
            if tool == .stamp { mark.text = stamp }
            if tool == .counter { mark.number = (marks.lazy.compactMap(\.number).max() ?? 0) + 1 }
            marks.append(mark); chosen = mark.id
            if tool == .counter { commit(before) }
            else if tool == .text || tool == .stamp {
                fitText(at: marks.count - 1, string: mark.text)
                if tool == .text { editText(marks[marks.count - 1]) }
                else { commit(before) }
            } else { drag = (p, .draw) }
        }
        needsDisplay = true
    }

    private func fitText(at i: Int, string: String) {
        let mark = marks[i], rect = mark.rect
        // 起点固定，只使用右侧剩余宽度；在极靠右的落笔位置预留一个字。
        let minWidth = ceil(mark.font.pointSize) + 2 * AnnotationTextLayout.inset.width + AnnotationTextLayout.caretSpace
        let x = min(rect.minX, max(0, sourceBounds.maxX - minWidth))
        let maxWidth = sourceBounds.maxX - x
        let layout = AnnotationTextLayout(string, mark: mark, maxWidth: maxWidth)
        let size = layout.size(font: mark.font)
        let box = CaptureGeometry.inside(CGRect(x: x, y: rect.maxY - size.height,
            width: min(maxWidth, size.width), height: size.height), sourceBounds)
        marks[i].a = box.origin; marks[i].b = CGPoint(x: box.maxX, y: box.maxY)
        updateEditorFrame(for: box)
    }
    private func editText(_ mark: CaptureMark) {
        let editor = AnnotationTextEditor(usingTextLayoutManager: false)
        editor.backgrounds = [mark.backgroundColor]
        editor.isRichText = false
        editor.drawsBackground = false
        editor.focusRingType = .none
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = false
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.heightTracksTextView = false
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = AnnotationTextLayout.inset
        editor.setAccessibilityLabel("标注文字")
        editor.font = mark.font
        editor.textColor = mark.color
        editor.insertionPointColor = mark.color
        editor.string = mark.text
        editor.typingAttributes = mark.textAttributes
        editor.delegate = self
        editor.contentDidChange = { [weak self] in self?.updateDraft() }
        textEditor = editor; drag = nil
        addSubview(editor)
        updateEditorFrame(for: mark.rect)
        window?.makeFirstResponder(editor)
        editor.selectAll(nil)
    }
    private func updateEditorFrame(for rect: CGRect) {
        guard let editor = textEditor, zoom > 0 else { return }
        let frame = CGRect(x: imageBox.minX + rect.minX * zoom, y: imageBox.minY + rect.minY * zoom,
                           width: rect.width * zoom, height: rect.height * zoom)
        let bounds = CGRect(origin: .zero, size: rect.size)
        let containerSize = CGSize(width: AnnotationTextLayout.lineWidth(rect.width), height: .greatestFiniteMagnitude)
        if editor.frame != frame { editor.frame = frame }
        if editor.bounds != bounds { editor.bounds = bounds }
        if editor.textContainer?.containerSize != containerSize { editor.textContainer?.containerSize = containerSize }
    }
    override func layout() {
        super.layout()
        if textEditor != nil, let mark = selectedMark { updateEditorFrame(for: mark.rect) }
    }
    private func updateDraft() {
        guard let editor = textEditor, let i = marks.firstIndex(where: { $0.id == chosen }) else { return }
        fitText(at: i, string: editor.string)
        needsDisplay = true
    }
    func finishText() {
        guard let editor = textEditor else { return }
        let text = editor.string
        textEditor = nil; editor.delegate = nil; editor.contentDidChange = nil
        editor.removeFromSuperview()
        if let i = marks.firstIndex(where: { $0.id == chosen }) {
            if text.isEmpty { marks.remove(at: i); chosen = nil; remember(before) }
            else {
                marks[i].text = text
                fitText(at: i, string: text)
                // 用定稿文字保存每次换色，撤销背景不会删字，空草稿也不会进入历史。
                for background in editor.backgrounds[...editor.backgroundIndex] {
                    marks[i].backgroundColor = background
                    remember(before)
                    before = marks
                }
                if editor.canRedoBackground {
                    future = editor.backgrounds[(editor.backgroundIndex + 1)...].reversed().map { background in
                        var next = marks
                        next[i].backgroundColor = background
                        return next
                    }
                }
            }
        }
        marksChanged()
    }
    func textDidEndEditing(_ obj: Notification) { finishText() }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, let i = marks.firstIndex(where: { $0.id == chosen }) else { return }
        drag.gesture.cursor.set()
        let p = local(convert(event.locationInWindow, from: nil))
        let delta = CGPoint(x: p.x - drag.start.x, y: p.y - drag.start.y)
        switch drag.gesture {
        case .draw:
            if !marks[i].points.isEmpty && marks[i].points.last != p { marks[i].points.append(p) }
            marks[i].b = p
        case .endpoint(let first):
            if first { marks[i].a = p } else { marks[i].b = p }
        case .resize(let handle):
            guard let old = before.first(where: { $0.id == chosen }) else { return }
            let r = handle.resized(old.rect, by: delta, within: sourceBounds)
            if old.tool == .text || old.tool == .stamp {
                let factor = max(r.width / max(1, old.rect.width), r.height / max(1, old.rect.height))
                marks[i].width = min(48, max(1.5, old.width * factor))
            }
            marks[i].a = r.origin; marks[i].b = CGPoint(x: r.maxX, y: r.maxY)
            if old.tool == .text || old.tool == .stamp { fitText(at: i, string: old.text) }
        case .move:
            guard let mark = before.first(where: { $0.id == chosen }) else { return }
            marks[i] = moved(mark, by: delta)
        }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        defer { updateCursor(at: event.locationInWindow) }
        guard let drag else { return }
        mouseDragged(with: event); self.drag = nil
        if case .draw = drag.gesture, let mark = selectedMark, mark.points.isEmpty,
           hypot(mark.a.x - mark.b.x, mark.a.y - mark.b.y) < 2 {
            marks.removeAll { $0.id == mark.id }; chosen = nil
        }
        commit(before)
    }
    private func moved(_ mark: CaptureMark, by delta: CGPoint) -> CaptureMark {
        // 序号按圆心落笔，选中靠边的圆点时也以圆心限位。
        let extent = mark.tool == .counter ? CGRect(origin: mark.a, size: .zero) : mark.rect
        let dx = max(-extent.minX, min(sourceBounds.width - extent.maxX, delta.x))
        let dy = max(-extent.minY, min(sourceBounds.height - extent.maxY, delta.y))
        var next = mark
        next.move(dx: dx, dy: dy)
        return next
    }
    override func keyDown(with event: NSEvent) {
        guard !editingLocked, !isRedacting, drag == nil, !isEditingText else { return }
        let pixel = CGSize(width: sourceBounds.width / CGFloat(snapshot.image.width),
                           height: sourceBounds.height / CGFloat(snapshot.image.height))
        if let delta = CaptureGeometry.arrowDelta(event, pixel: pixel),
           let index = marks.firstIndex(where: { $0.id == chosen }) {
            let old = marks
            marks[index] = moved(marks[index], by: delta)
            guard old != marks else { return }
            if event.isARepeat { marksChanged() } else { commit(old) }
            return
        }
        if [51, 117].contains(event.keyCode), let chosen {
            let old = marks; marks.removeAll { $0.id == chosen }; self.chosen = nil; commit(old)
        } else { super.keyDown(with: event) }
    }

    // 截图和贴图使用同一份打码状态，避免识别未完就导出未遮挡的画面。
    func toggleRedaction(completion: @escaping (Result<Int, Error>) -> Void) {
        if isRedacting { cancelRedaction(); return }
        guard !editingLocked, let image = flattened() else { NSSound.beep(); return }
        let recognize = recognizeLines
        redactionTask = Task { [weak self] in
            do {
                let lines = try await recognize(image)
                guard !Task.isCancelled, let self else { return }
                let regions = CaptureOCR.sensitiveRegions(in: lines, size: snapshot.frame.size)
                redactionTask = nil
                redactRegions(regions)
                completion(.success(regions.count))
            } catch {
                guard !Task.isCancelled, let self else { return }
                redactionTask = nil
                onChange?()
                completion(.failure(error))
            }
        }
        onChange?()
    }

    func cancelRedaction() {
        guard let task = redactionTask else { return }
        redactionTask = nil
        task.cancel()
        onChange?()
    }

    func redactRegions(_ regions: [CGRect]) {
        let old = marks
        for region in regions {
            let rect = region.intersection(sourceBounds)
            guard !rect.isEmpty, !marks.contains(where: { $0.tool == .redact && $0.points.isEmpty && $0.rect == rect }) else { continue }
            marks.append(CaptureMark(id: UUID(), tool: .redact, a: rect.origin, b: CGPoint(x: rect.maxX, y: rect.maxY), width: style.width))
        }
        chosen = nil; commit(old)
    }
}
