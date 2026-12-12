import AppKit
import SwiftUI

private let pinCornerRadius: CGFloat = 6

enum PinShadowStrength: String, CaseIterable {
    case light = "轻", medium = "中", strong = "重"

    var blur: CGFloat {
        switch self { case .light: return 5; case .medium: return 8; case .strong: return 12 }
    }
    var opacity: CGFloat {
        switch self { case .light: return 0.28; case .medium: return 0.38; case .strong: return 0.50 }
    }
}

/// 阴影单独绘制在贴图下方的穿透窗口中，保持画面和鼠标命中范围一致。
@MainActor
final class PinShadowView: NSView {
    static let margin: CGFloat = 26
    var silhouette = CGRect.zero
    var strength = PinShadowStrength.light
    var hovered = false
    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext, !silhouette.isEmpty else { return }
        let path = HandworkStyle.shape(pinCornerRadius).path(in: silhouette).cgPath
        cg.saveGState()
        cg.addRect(bounds); cg.addPath(path); cg.clip(using: .evenOdd)
        let color: NSColor = hovered ? selectionColor : .black
        cg.setShadow(offset: CGSize(width: 0, height: hovered ? 0 : -1.5), blur: strength.blur,
                     color: color.withAlphaComponent(strength.opacity).cgColor)
        cg.setFillColor(NSColor.black.cgColor); cg.addPath(path); cg.fillPath()
        cg.restoreGState()
    }
}

@MainActor
final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isKeyWindow, attachedSheet == nil, contentView?.menu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class PinSurface: NSView {
    let picture = NSImageView()
    weak var pin: PinnedImage?
    private let outline = NSView()
    private let capsule = CapturePlateMaterial(frame: .zero, radius: 13)
    private let closeButton = CaptureIconButton()
    private let menuButton = CaptureIconButton()
    private let transparency = NSSlider(value: 0, minValue: 0, maxValue: 90, target: nil, action: nil)
    private var tracking: NSTrackingArea?
    private(set) var hovered = false
    private var press: (screenPoint: CGPoint, frame: CGRect, corner: SelectionHandle?)?
    var imageRect = CGRect.zero { didSet { needsLayout = true } }
    private var fitsButtons: Bool { imageRect.width >= 60 && imageRect.height >= 36 }
    private var fitsSlider: Bool { imageRect.width >= 130 && fitsButtons }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.imageFrameStyle = .none
        picture.wantsLayer = true
        picture.layer?.cornerRadius = pinCornerRadius
        picture.layer?.cornerCurve = .continuous
        picture.layer?.masksToBounds = true
        addSubview(picture)
        outline.wantsLayer = true
        outline.layer?.cornerRadius = pinCornerRadius
        outline.layer?.cornerCurve = .continuous
        outline.alphaValue = 0
        outline.setAccessibilityElement(false)
        addSubview(outline)
        addSubview(capsule)
        for (button, symbol, name, action) in [
            (closeButton, "xmark", "关闭贴图", #selector(closePin)),
            (menuButton, "ellipsis", "贴图操作", #selector(openMenu))
        ] {
            button.isBordered = false; button.imagePosition = .imageOnly; button.refusesFirstResponder = true
            (button.cell as? NSButtonCell)?.highlightsBy = []
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)
            button.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
            button.contentTintColor = HandworkStyle.nsTextPrimary
            button.interactionTint = button === closeButton ? HandworkStyle.nsDanger : selectionColor
            button.setAccessibilityLabel(name); button.toolTip = name
            button.target = self; button.action = action
            addSubview(button)
        }
        menuButton.toolTip = "贴图操作 · 拖动移动，滚轮缩放，双击关闭"
        transparency.controlSize = .mini
        transparency.trackFillColor = selectionColor
        transparency.isContinuous = true
        transparency.target = self; transparency.action = #selector(adjustTransparency)
        transparency.setAccessibilityLabel("贴图透明度"); transparency.toolTip = "贴图透明度"
        addSubview(transparency)
        updateOutline()
        updateControls()
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }
    func setHovered(_ value: Bool) {
        guard hovered != value else { return }
        hovered = value
        updateControls()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.13
            outline.animator().alphaValue = value ? 1 : 0
        }
        pin?.updateShadow()
    }
    private func updateControls() {
        capsule.isHidden = !hovered || !fitsButtons
        closeButton.isHidden = capsule.isHidden
        menuButton.isHidden = capsule.isHidden
        transparency.isHidden = !hovered || !fitsSlider
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateOutline()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateOutline()
    }
    private func updateOutline() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            outline.layer?.borderColor = selectionColor.withAlphaComponent(0.85).cgColor
            outline.layer?.borderWidth = HandworkStyle.hairline(window?.backingScaleFactor ?? 1)
        }
    }
    override func layout() {
        super.layout()
        picture.frame = imageRect
        outline.frame = imageRect
        updateControls()
        guard fitsButtons else { return }
        let button: CGFloat = 20, inset: CGFloat = 4, gap: CGFloat = 3
        let sliderWidth = fitsSlider ? min(80, imageRect.width - 68) : 0
        let width = inset * 2 + button * 2 + gap + (fitsSlider ? sliderWidth + gap : 0)
        let plate = CGRect(x: imageRect.midX - width / 2, y: imageRect.maxY - 31, width: width, height: 26)
        capsule.frame = plate
        let y = plate.midY - button / 2
        closeButton.frame = CGRect(x: plate.minX + inset, y: y, width: button, height: button)
        menuButton.frame = CGRect(x: plate.maxX - inset - button, y: y, width: button, height: button)
        transparency.frame = CGRect(x: closeButton.frame.maxX + gap, y: y, width: sliderWidth, height: button)
    }
    func setOpacity(_ opacity: CGFloat) {
        picture.alphaValue = opacity
        let value = (1 - opacity) * 100
        transparency.doubleValue = value
        transparency.setAccessibilityValueDescription("\(Int(value.rounded()))%")
    }
    @objc private func adjustTransparency() { setOpacity(1 - transparency.doubleValue / 100) }
    @objc private func closePin() { pin?.requestClose() }
    @objc private func openMenu() { menu?.popUp(positioning: nil, at: CGPoint(x: menuButton.frame.maxX, y: menuButton.frame.minY - 2), in: self) }
    override func menu(for event: NSEvent) -> NSMenu? { menu }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let result = super.hitTest(point)
        return result === picture || result === outline ? self : result
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {
        guard let window, let pin else { return }
        if event.clickCount == 2 { press = nil; pin.requestClose(); return }
        window.makeKey(); window.makeFirstResponder(self)
        let local = convert(event.locationInWindow, from: nil)
        let corner = SelectionHandle.all.first {
            $0.x != 0 && $0.y != 0 && hypot($0.point(in: imageRect).x - local.x, $0.point(in: imageRect).y - local.y) <= 5
        }
        press = (window.convertPoint(toScreen: event.locationInWindow), pin.imageFrame, corner)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let press, let window, let pin else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let dx = point.x - press.screenPoint.x, dy = point.y - press.screenPoint.y
        if let corner = press.corner {
            pin.dragCorner(corner, of: press.frame, dx: dx, dy: dy)
        } else {
            pin.moveImage(to: CGPoint(x: press.frame.minX + dx, y: press.frame.minY + dy))
        }
    }
    override func mouseUp(with event: NSEvent) { press = nil; pin?.noteDisplay() }
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty, event.scrollingDeltaY != 0 else { return }
        let amount = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.012 : event.scrollingDeltaY * 0.11
        pin?.zoom(by: exp(max(-0.45, min(0.45, amount))))
    }
    override func magnify(with event: NSEvent) { pin?.zoom(by: max(0.2, 1 + event.magnification)) }
    override func keyDown(with event: NSEvent) {
        if menu?.performKeyEquivalent(with: event) != true { super.keyDown(with: event) }
    }
}
