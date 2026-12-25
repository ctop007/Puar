import AppKit
import SwiftUI

var selectionColor: NSColor { HandworkStyle.nsAccent }
let recordingSelectionColor = NSColor(srgbRed: 0.23, green: 0.63, blue: 1, alpha: 1)

enum RegionAction: String {
    case annotate = "标注", oval = "椭圆", stamp = "表情", arrow = "箭头", pen = "画笔", redact = "马赛克", text = "文字"
    case counter = "序号", highlighter = "高亮"
    case select = "选择", translate = "翻译", extract = "提取文字", scrollCapture = "长截图", redraw = "重选"
    case undo = "撤销", redo = "重做", save = "存为 PNG…", pin = "贴图", share = "分享", cancel = "取消", copy = "复制"
    case record = "录屏", finishAnnotation = "完成标注"

    var symbol: String {
        switch self {
        case .annotate: return "square"
        case .oval: return "circle"
        case .stamp: return "face.smiling"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil"
        case .highlighter: return "highlighter"
        case .redact: return "checkerboard.rectangle"
        case .text: return "t.square"
        case .counter: return "1.circle"
        case .select: return "cursorarrow"
        case .translate: return "translate"
        case .extract: return "text.viewfinder"
        case .scrollCapture: return "rectangle.expand.vertical"
        case .redraw: return "viewfinder"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .save: return "square.and.arrow.down"
        case .pin: return "pin"
        case .record: return "video"
        case .share: return "arrowshape.turn.up.right"
        case .cancel: return "xmark"
        case .copy, .finishAnnotation: return "checkmark"
        }
    }
    var tool: AnnotationTool? {
        switch self {
        case .annotate: return .box
        case .oval: return .oval
        case .stamp: return .stamp
        case .arrow: return .arrow
        case .pen: return .pen
        case .highlighter: return .highlighter
        case .redact: return .redact
        case .text: return .text
        case .counter: return .counter
        case .select: return .select
        default: return nil
        }
    }
    var label: String {
        switch self {
        case .annotate: return "矩形标注"
        case .oval: return "椭圆标注"
        case .stamp: return "表情贴纸"
        case .arrow: return "箭头标注"
        case .pen: return "画笔"
        case .highlighter: return "高亮荧光笔"
        case .redact: return "马赛克打码"
        case .text: return "文字标注"
        case .counter: return "序号标注"
        case .select: return "选择和移动标注"
        case .translate: return "截屏翻译"
        case .extract: return "提取并复制文字"
        case .scrollCapture: return "滚动长截图"
        case .redraw: return "重新框选"
        case .record: return "录制此选区"
        case .save: return "保存为 PNG"
        case .pin: return "贴图到桌面"
        case .copy: return "完成并复制截图"
        default: return rawValue
        }
    }
    var hoverTip: String {
        switch self {
        case .copy, .finishAnnotation: label + " (↩)"
        case .save: label + " (⌘S)"
        case .undo: label + " (⌘Z)"
        case .redo: label + " (⇧⌘Z)"
        case .select: label + " · 方向键微调"
        default: label
        }
    }
}

/// 截图与贴图工具栏的悬浮功能提示胶囊，直接绘制在同一覆盖层内，避免系统 Tooltip 被全屏截屏窗口遮挡或延迟。
@MainActor
final class CaptureHoverTip: NSView {
    private static let height: CGFloat = 24
    private let glass: CapturePlateMaterial
    let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        let tint = NSColor(srgbRed: 0.055, green: 0.14, blue: 0.115, alpha: 0.88)
        let edge = NSColor(srgbRed: 0.70, green: 0.93, blue: 0.83, alpha: 0.42)
        glass = CapturePlateMaterial(frame: .zero, radius: 7, tint: tint, edge: edge)
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.22
        layer?.shadowRadius = 5
        layer?.shadowOffset = CGSize(width: 0, height: -1.5)

        glass.material = .hudWindow
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)

        label.font = SafeDrawingFont.system(ofSize: 11.5, weight: .medium)
        label.textColor = NSColor(srgbRed: 0.95, green: 0.98, blue: 0.96, alpha: 1)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        setAccessibilityElement(false)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ text: String, for button: NSView, in container: NSView, avoid: CGRect? = nil) {
        if label.stringValue != text { label.stringValue = text }
        let safe = container.bounds.insetBy(dx: 6, dy: 6)
        let textSize = label.intrinsicContentSize
        let width = min(safe.width, ceil(textSize.width) + 18)
        let size = CGSize(width: width, height: Self.height)
        setFrameSize(size)
        glass.frame = bounds
        label.frame = CGRect(x: 6, y: floor((size.height - textSize.height) / 2),
                             width: max(0, size.width - 12), height: textSize.height)
        layer?.shadowPath = RoundedRectangle(cornerRadius: 7, style: .continuous).path(in: bounds).cgPath

        let anchor = button.convert(button.bounds, to: container)
        let gap: CGFloat = 6
        let preferredX = anchor.midX - size.width / 2
        let clampedX = min(max(preferredX, safe.minX), safe.maxX - size.width)
        let aboveRect = CGRect(x: clampedX, y: anchor.maxY + gap, width: size.width, height: size.height)
        let belowRect = CGRect(x: clampedX, y: anchor.minY - gap - size.height, width: size.width, height: size.height)

        let aboveFits = aboveRect.maxY <= safe.maxY && (avoid == nil || !aboveRect.intersects(avoid!))
        let belowFits = belowRect.minY >= safe.minY && (avoid == nil || !belowRect.intersects(avoid!))
        let chosen: CGRect
        if aboveFits {
            chosen = aboveRect
        } else if belowFits {
            chosen = belowRect
        } else if aboveRect.maxY <= safe.maxY {
            chosen = aboveRect
        } else {
            chosen = CaptureGeometry.inside(belowRect, safe)
        }
        setFrameOrigin(container.backingAlignedRect(chosen, options: .alignAllEdgesNearest).origin)
        if superview !== container {
            removeFromSuperview()
            container.addSubview(self)
        } else {
            // 确保提示胶囊始终绘制在工具栏和样式栏上方。
            container.addSubview(self, positioned: .above, relativeTo: nil)
        }
        isHidden = false
    }

    func hide() {
        isHidden = true
    }
}

@MainActor
final class CapturePlateMaterial: NSVisualEffectView {
    private let face = NSView()
    private let rules = CAShapeLayer()
    private let tint: NSColor?
    private let edge: NSColor?
    var dividers = [CGRect]() { didSet { refreshFinish() } }

    init(frame: CGRect, radius: CGFloat, tint: NSColor? = nil, edge: NSColor? = nil) {
        self.tint = tint
        self.edge = edge
        super.init(frame: frame)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        face.frame = bounds
        face.autoresizingMask = [.width, .height]
        face.wantsLayer = true
        face.layer?.cornerRadius = radius
        face.layer?.cornerCurve = .continuous
        rules.frame = bounds
        face.layer?.addSublayer(rules)
        addSubview(face)
        setAccessibilityElement(false)
        refreshFinish()
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshFinish()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshFinish()
    }
    private func refreshFinish() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        let pixel = 1 / scale
        effectiveAppearance.performAsCurrentDrawingAppearance {
            face.layer?.backgroundColor = (tint ?? HandworkStyle.nsSurface.withAlphaComponent(0.76)).cgColor
            face.layer?.borderColor = (edge ?? HandworkStyle.nsStroke).cgColor
            face.layer?.borderWidth = pixel
            rules.fillColor = HandworkStyle.nsStrokeStrong.cgColor
        }
        let path = CGMutablePath()
        for line in dividers {
            path.addRect(CGRect(x: (line.minX * scale).rounded() / scale, y: line.minY, width: pixel, height: line.height))
        }
        rules.contentsScale = scale
        rules.path = path
    }
}

@MainActor
class RegionPlate: NSView {
    let material: CapturePlateMaterial
    private let hoverTipView = CaptureHoverTip()

    init(size: CGSize) {
        let frame = CGRect(origin: .zero, size: size)
        let radius: CGFloat = 9
        material = CapturePlateMaterial(frame: frame, radius: radius)
        super.init(frame: frame)
        wantsLayer = true
        let outline = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: bounds).cgPath
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 6
        layer?.shadowOffset = CGSize(width: 0, height: -2.5)
        layer?.shadowPath = outline
        let contact = CALayer()
        contact.frame = bounds
        contact.shadowColor = NSColor.black.cgColor
        contact.shadowOpacity = 0.14
        contact.shadowRadius = 1.5
        contact.shadowOffset = CGSize(width: 0, height: -1)
        contact.shadowPath = outline
        layer?.addSublayer(contact)
        addSubview(material)
    }
    required init?(coder: NSCoder) { nil }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func removeFromSuperview() {
        hideHoverTip()
        hoverTipView.removeFromSuperview()
        super.removeFromSuperview()
    }

    /// 展示当前悬浮按钮对应的功能名称提示，并尽量避开同级样式面板。
    func showHoverTip(_ text: String, for button: NSView) {
        guard let container = superview else { return }
        let siblingPlate = container.subviews.first { $0 !== self && $0 is RegionPlate && !$0.isHidden }?.frame
        hoverTipView.show(text, for: button, in: container, avoid: siblingPlate)
    }

    func hideHoverTip() {
        hoverTipView.hide()
    }
}

@MainActor
class CaptureIconButton: NSButton {
    private var tracking: NSTrackingArea?
    private var hovered = false
    var restingFill: NSColor?
    var interactionTint = NSColor.labelColor
    var hoverTipText: String?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) {
        hovered = true
        needsDisplay = true
        if let tip = hoverTipText, let plate = superview as? RegionPlate {
            plate.showHoverTip(tip, for: self)
        }
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
        (superview as? RegionPlate)?.hideHoverTip()
    }
    override func mouseDown(with event: NSEvent) {
        (superview as? RegionPlate)?.hideHoverTip()
        super.mouseDown(with: event)
    }
    override func draw(_ dirtyRect: NSRect) {
        let face = bounds.insetBy(dx: 2, dy: max(1, (bounds.height - 26) / 2))
        let path = NSBezierPath(roundedRect: face, xRadius: 7, yRadius: 7)
        if let restingFill {
            restingFill.setFill()
            path.fill()
        }
        if isEnabled && (hovered || isHighlighted) {
            interactionTint.withAlphaComponent(isHighlighted ? 0.16 : 0.08).setFill()
            path.fill()
        }
        super.draw(dirtyRect)
    }
}

@MainActor
final class RegionToolButton: CaptureIconButton {
    let item: RegionAction
    private var isCompletion: Bool { item == .copy || item == .finishAnnotation }

    init(_ item: RegionAction, target: AnyObject, action: Selector) {
        self.item = item
        super.init(frame: .zero)
        self.target = target; self.action = action
        title = item.rawValue
        identifier = NSUserInterfaceItemIdentifier(item.rawValue)
        image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
        symbolConfiguration = .init(pointSize: 13.5, weight: isCompletion ? .semibold : .medium)
        imagePosition = .imageOnly
        isBordered = false; refusesFirstResponder = true
        (cell as? NSButtonCell)?.highlightsBy = []
        (cell as? NSButtonCell)?.showsStateBy = []
        setAccessibilityLabel(item.label)
        hoverTipText = item.hoverTip
        toolTip = item.hoverTip
    }
    required init?(coder: NSCoder) { nil }
    func update(canvas: MarkCanvas?) {
        let active = item.tool != nil && item.tool == canvas?.tool
        state = active ? .on : .off
        if canvas?.isRedacting == true { isEnabled = item == .cancel }
        else if item == .undo { isEnabled = canvas?.canUndo == true }
        else if item == .redo { isEnabled = canvas?.canRedo == true }
        else { isEnabled = true }
        if active || isCompletion {
            contentTintColor = HandworkStyle.nsInkAccent
            restingFill = active ? HandworkStyle.nsSoftAccent : selectionColor.withAlphaComponent(0.11)
            interactionTint = selectionColor
        } else {
            contentTintColor = item == .cancel ? HandworkStyle.nsDanger : HandworkStyle.nsTextPrimary
            restingFill = nil
            interactionTint = item == .cancel ? HandworkStyle.nsDanger : HandworkStyle.nsTextPrimary
        }
        alphaValue = isEnabled ? 1 : 0.52
        needsDisplay = true
    }
}

@MainActor
final class RegionToolbar: RegionPlate {
    private static let drawing: [RegionAction] = [.annotate, .oval, .stamp, .arrow, .pen, .highlighter, .redact, .text, .counter]

    convenience init(translate: Bool, record: Bool = true, availableWidth: CGFloat, target: AnyObject, action: Selector) {
        self.init(groups: [Self.drawing,
            [.select] + (translate ? [.translate] : []) + [.extract, .scrollCapture] + (record ? [.record] : []) + [.redraw],
            [.undo, .redo, .save, .pin, .share, .cancel, .copy]],
            label: "截图工具", availableWidth: availableWidth, target: target, action: action)
    }

    convenience init(pinEditorWidth: CGFloat, target: AnyObject, action: Selector) {
        self.init(groups: [Self.drawing + [.select], [.undo, .redo], [.cancel, .finishAnnotation]],
                  label: "贴图标注工具", availableWidth: pinEditorWidth, target: target, action: action)
    }

    private init(groups: [[RegionAction]], label: String, availableWidth: CGFloat, target: AnyObject, action: Selector) {
        let count = groups.map(\.count).reduce(0, +)
        let dividers = CGFloat(groups.count - 1)
        let minimum: CGFloat = 22
        // 保持紧凑的按钮尺寸与组间留白，窄屏与常规选区下都不会显得臃肿。
        let compact = availableWidth < CGFloat(count) * minimum + 8 + 6 * dividers
        let inset: CGFloat = compact ? 2 : 4
        let gap: CGFloat = compact ? 3 : 6
        let w = min(31, max(minimum, floor((availableWidth - 2 * inset - gap * dividers) / CGFloat(count))))
        let h: CGFloat = w >= 28 ? 34 : 30
        var positions: [(RegionAction, CGFloat, Int)] = [], rules: [(CGFloat, Int)] = []
        var x = inset, row = 0, widest: CGFloat = 0
        for (index, group) in groups.enumerated() {
            if index > 0 {
                if x + gap + w * CGFloat(group.count) + inset > availableWidth { widest = max(widest, x); x = inset; row += 1 }
                else { rules.append((x + floor(gap / 2), row)); x += gap }
            }
            for item in group {
                if x > inset && x + w + inset > availableWidth { widest = max(widest, x); x = inset; row += 1 }
                positions.append((item, x, row)); x += w
            }
        }
        super.init(size: CGSize(width: max(widest, x) + inset, height: CGFloat(row + 1) * h))
        setAccessibilityRole(.toolbar); setAccessibilityLabel(label)
        for (item, x, r) in positions {
            let button = RegionToolButton(item, target: target, action: action)
            button.frame = CGRect(x: x, y: CGFloat(row-r)*h, width: w, height: h)
            addSubview(button)
        }
        material.dividers = rules.map { CGRect(x: $0.0, y: CGFloat(row - $0.1) * h + (h - 14) / 2, width: 1, height: 14) }
    }
    required init?(coder: NSCoder) { nil }
}

enum RegionStyleChoice {
    case width(Int), color(Int), textBackground(Int), fill, stamp(String), autoRedact

    @MainActor func apply(to canvas: MarkCanvas, autoRedact: () -> Void) {
        switch self {
        case .width(let i): canvas.changeStyle(width: AnnotationStyle.widths[i])
        case .color(let i): canvas.changeStyle(color: AnnotationStyle.colors[i].1)
        case .textBackground(let i): canvas.changeStyle(textBackground: AnnotationStyle.textBackgrounds[i].1)
        case .fill: canvas.changeStyle(filled: !canvas.style.filled)
        case .stamp(let text): canvas.stamp = text
        case .autoRedact: autoRedact()
        }
    }
}

@MainActor
private final class StyleButton: NSButton {
    let choice: RegionStyleChoice
    let tool: AnnotationTool
    var selected = false
    private var tracking: NSTrackingArea?
    init(_ choice: RegionStyleChoice, tool: AnnotationTool, label: String) {
        self.choice = choice; self.tool = tool
        super.init(frame: .zero)
        isBordered = false; refusesFirstResponder = true; title = label; toolTip = label
        setAccessibilityLabel(label)
    }
    required init?(coder: NSCoder) { nil }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) {
        if let plate = superview as? RegionPlate, !title.isEmpty {
            plate.showHoverTip(title, for: self)
        }
    }
    override func mouseExited(with event: NSEvent) {
        (superview as? RegionPlate)?.hideHoverTip()
    }
    override func mouseDown(with event: NSEvent) {
        (superview as? RegionPlate)?.hideHoverTip()
        super.mouseDown(with: event)
    }
    override func draw(_ dirtyRect: NSRect) {
        let ink = selected ? HandworkStyle.nsInkAccent : HandworkStyle.nsTextSecondary
        let pixel = 1 / (window?.backingScaleFactor ?? 1)
        let face = bounds.insetBy(dx: 1, dy: 5)
        let chip = NSBezierPath(roundedRect: face, xRadius: 8, yRadius: 8)
        if selected {
            switch choice {
            case .color: break
            default:
                HandworkStyle.nsSoftAccent.setFill()
                chip.fill()
            }
        }
        if isHighlighted && isEnabled {
            selectionColor.withAlphaComponent(0.12).setFill()
            chip.fill()
        }

        func centeredRect(_ edge: CGFloat) -> CGRect {
            CGRect(x: bounds.midX - edge / 2, y: bounds.midY - edge / 2, width: edge, height: edge)
        }
        func centeredText(_ text: String, color: NSColor, size: CGFloat) {
            let available = max(1, face.width - 4)
            let fitted = min(size, available / CGFloat(text.count))
            let value = NSAttributedString(string: text, attributes: SafeDrawingFont.attributes(
                font: SafeDrawingFont.system(ofSize: fitted, weight: .medium),
                foregroundColor: color
            ))
            let size = value.size()
            value.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
        }

        switch choice {
        case .width(let i):
            if tool.usesSizeLabels {
                centeredText(["小", "中", "大"][i], color: ink, size: 12)
            } else {
                let diameter = min(CGFloat((i + 1) * 4), face.width)
                ink.setFill()
                NSBezierPath(ovalIn: centeredRect(diameter)).fill()
            }
        case .color(let i):
            let diameter = max(1, min(23, face.width))
            if selected {
                selectionColor.setFill()
                NSBezierPath(ovalIn: centeredRect(diameter)).fill()
                HandworkStyle.nsSurface.setFill()
                NSBezierPath(ovalIn: centeredRect(diameter * 0.84)).fill()
            }
            let dot = NSBezierPath(ovalIn: centeredRect(diameter * 0.67))
            AnnotationStyle.colors[i].1.setFill()
            dot.fill()
            NSColor.labelColor.withAlphaComponent(0.20).setStroke()
            dot.lineWidth = pixel
            dot.stroke()
        case .textBackground(let i):
            let rect = centeredRect(max(1, min(16, face.width - 4)))
            let swatch: NSBezierPath
            if let color = AnnotationStyle.textBackgrounds[i].1 {
                swatch = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
                color.setFill()
                swatch.fill()
                (selected ? ink : NSColor.labelColor.withAlphaComponent(0.35)).setStroke()
            } else {
                swatch = NSBezierPath(ovalIn: rect)
                let slash = rect.insetBy(dx: rect.width * 0.15, dy: rect.height * 0.15)
                swatch.move(to: CGPoint(x: slash.minX, y: slash.minY))
                swatch.line(to: CGPoint(x: slash.maxX, y: slash.maxY))
                ink.setStroke()
            }
            swatch.lineWidth = selected ? 1.5 : 1
            swatch.stroke()
        case .fill:
            let edge = centeredRect(min(15, face.width))
            let shape = NSBezierPath(roundedRect: edge, xRadius: 3, yRadius: 3)
            ink.setStroke()
            shape.lineWidth = 1.4
            shape.stroke()
            ink.setFill()
            NSBezierPath(roundedRect: edge.insetBy(dx: 3, dy: 3), xRadius: 1, yRadius: 1).fill()
        case .stamp(let text):
            centeredText(text, color: ink, size: 16)
        case .autoRedact:
            let rect = bounds.insetBy(dx: 1, dy: 7)
            let pill = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
            selectionColor.withAlphaComponent(isHighlighted ? 0.15 : 0.07).setFill()
            pill.fill()
            selectionColor.withAlphaComponent(0.34).setStroke()
            pill.lineWidth = pixel
            pill.stroke()
            centeredText(title, color: HandworkStyle.nsInkAccent, size: 11.5)
        }
    }
}

@MainActor
final class RegionStylePalette: RegionPlate {
    static let height: CGFloat = 32
    let tool: AnnotationTool
    private var apply: (RegionStyleChoice) -> Void
    init(canvas: MarkCanvas, availableWidth: CGFloat, apply: @escaping (RegionStyleChoice) -> Void) {
        self.apply = apply
        let tool = canvas.paletteTool ?? canvas.tool
        self.tool = tool
        let sizeNames = tool.usesSizeLabels ? ["小", "中", "大"] : ["细", "中", "粗"]
        var first = sizeNames.enumerated().map { (RegionStyleChoice.width($0.offset), $0.element, CGFloat(26)) }
        if tool.isShape { first.append((.fill, "填充图形", 28)) }
        let second: [(RegionStyleChoice, String, CGFloat)]
        if tool == .redact { second = [(.autoRedact, "一键打码", 62)] }
        else if tool == .stamp { second = AnnotationStyle.stamps.map { (.stamp($0), $0, 28) } }
        else {
            second = AnnotationStyle.colors.enumerated().map { (.color($0.offset), tool == .text ? $0.element.0 + "文字" : $0.element.0, 28) }
        }
        var groups = [first, second]
        if tool == .text {
            groups.append(AnnotationStyle.textBackgrounds.enumerated().map { i, background in
                (.textBackground(i), background.1 == nil ? background.0 : background.0 + "背景", 26)
            })
        }
        let natural = groups.flatMap { $0 }.reduce(16 + 7 * CGFloat(groups.count - 1)) { $0 + $1.2 }
        let width = min(natural, max(0, availableWidth)), scale = width / natural
        super.init(size: CGSize(width: width, height: Self.height))
        setAccessibilityRole(.group); setAccessibilityLabel(tool.rawValue + "样式")
        var x = 8 * scale
        var dividers = [CGRect]()
        for (idx, group) in groups.enumerated() {
            if idx > 0 {
                dividers.append(CGRect(x: x + 3 * scale, y: 10, width: 1, height: 16))
                x += 7 * scale
            }
            for (choice, label, width) in group {
                let button = StyleButton(choice, tool: tool, label: label)
                button.frame = CGRect(x: x, y: 0, width: width * scale, height: Self.height)
                button.target = self; button.action = #selector(pick(_:))
                addSubview(button); x += width * scale
            }
        }
        material.dividers = dividers
        update(canvas)
    }
    required init?(coder: NSCoder) { nil }
    @objc private func pick(_ sender: StyleButton) { apply(sender.choice) }
    func update(_ canvas: MarkCanvas) {
        let style = canvas.style
        for case let button as StyleButton in subviews {
            button.isEnabled = !canvas.isRedacting
            switch button.choice {
            case .width(let i): button.selected = style.width == AnnotationStyle.widths[i]
            case .color(let i): button.selected = style.color == AnnotationStyle.colors[i].1
            case .textBackground(let i): button.selected = style.textBackground == AnnotationStyle.textBackgrounds[i].1
            case .fill: button.selected = style.filled
            case .stamp(let text): button.selected = canvas.stamp == text
            case .autoRedact:
                button.isEnabled = true
                button.title = canvas.isRedacting ? "取消打码" : "一键打码"
                button.toolTip = button.title
                button.setAccessibilityLabel(button.title)
            }
            button.alphaValue = button.isEnabled ? 1 : 0.5
            button.state = button.selected ? .on : .off
            button.needsDisplay = true
        }
    }
}
