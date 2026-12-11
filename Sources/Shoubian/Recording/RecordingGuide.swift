import AppKit
import QuartzCore

/// 录制指引由窗口服务器叠加显示，ScreenCaptureKit 会从录制内容中排除本应用窗口。
@MainActor
final class RecordingGuide {
    enum Phase: Equatable { case setup, countdown(Int), running, paused }

    private var window: CapturePanel?
    private let view = GuideView()
    private var mouseMonitors: [Any] = []
    var onCancel: (() -> Void)?
    var onAdjust: ((NSScreen, CGRect) -> Void)?

    func show(_ phase: Phase, target: CGRect, screen: NSScreen, clicks: Bool, adjustable: Bool = false) {
        let panel = window ?? CapturePanel.overlay(frame: screen.frame, content: view, orderFront: false) { [weak self] in
            self?.onCancel?()
        }
        panel.title = "录制范围"
        panel.ignoresMouseEvents = !adjustable
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window = panel
        let frame: CGRect
        switch phase {
        case .setup, .countdown:
            frame = screen.frame
            panel.level = .statusBar
        case .running, .paused:
            frame = target.integral
            panel.level = .floating
        }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        let local = target.offsetBy(dx: -frame.minX, dy: -frame.minY)
        if adjustable {
            let selector: RegionSelector
            if let existing = panel.contentView as? RegionSelector, existing.scale == screen.backingScaleFactor { selector = existing }
            else {
                selector = RegionSelector(frame: CGRect(origin: .zero, size: frame.size), backdrop: nil,
                                          scale: screen.backingScaleFactor, direct: true)
                panel.contentView = selector
            }
            selector.setRecordingRange(local)
            selector.onCancel = { [weak self] in self?.onCancel?() }
            selector.onSelect = { [weak self] rect, _ in
                self?.onAdjust?(screen, rect.offsetBy(dx: frame.minX, dy: frame.minY))
            }
        } else {
            if panel.contentView !== view { panel.contentView = view }
            view.update(phase, target: local, scale: screen.backingScaleFactor)
        }
        if case .countdown = phase { panel.makeKeyAndOrderFront(nil) }
        else if !panel.isVisible { panel.orderFrontRegardless() }
        monitorClicks(clicks && phase == .running)
    }

    func hide() {
        monitorClicks(false)
        view.clearAnimations()
        window?.orderOut(nil)
    }

    private func monitorClicks(_ enabled: Bool) {
        if !enabled {
            mouseMonitors.forEach(NSEvent.removeMonitor)
            mouseMonitors.removeAll()
        } else if mouseMonitors.isEmpty {
            let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            let flash: (NSEvent) -> Void = { [weak self] event in
                guard let self, let window, let point = event.cgEvent?.location,
                      let primary = NSScreen.screens.first else { return }
                let global = CGPoint(x: point.x, y: primary.frame.maxY - point.y)
                view.click(at: view.convert(window.convertPoint(fromScreen: global), from: nil))
            }
            if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: flash) { mouseMonitors.append(global) }
            if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in flash(event); return event }) {
                mouseMonitors.append(local)
            }
        }
    }

    /// 优先将控件放在选区下方，全屏录制时回退到屏幕内的可见位置。
    static func controlsFrame(size: CGSize, target: CGRect, visible: CGRect) -> CGRect {
        let safe = visible.insetBy(dx: 6, dy: 6)
        let x = target.midX - size.width / 2
        let below = CGRect(origin: CGPoint(x: x, y: target.minY - 8 - size.height), size: size)
        if below.minY >= safe.minY { return CaptureGeometry.inside(below, safe) }
        let above = CGRect(origin: CGPoint(x: x, y: target.maxY + 8), size: size)
        if above.maxY <= safe.maxY { return CaptureGeometry.inside(above, safe) }
        if let outside = RecordingScope.controlFrame(size: size, near: target, in: safe) { return outside }
        return CaptureGeometry.inside(CGRect(origin: CGPoint(x: x, y: target.minY + 10), size: size), safe)
    }
}

@MainActor
private final class GuideView: NSView {
    private let corners = CAShapeLayer()
    private let rings = CALayer()
    private var phase: RecordingGuide.Phase?
    private var target = CGRect.zero
    private var scale: CGFloat = 1
    private let red = NSColor(srgbRed: 1, green: 0.27, blue: 0.32, alpha: 1)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        corners.fillColor = nil
        corners.lineJoin = .round
        corners.lineCap = .round
        corners.shadowColor = NSColor.black.cgColor
        corners.shadowOpacity = 0.5
        corners.shadowRadius = 1.5
        corners.shadowOffset = .zero
        layer?.addSublayer(corners)
        layer?.addSublayer(rings)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }

    func update(_ next: RecordingGuide.Phase, target: CGRect, scale: CGFloat) {
        let animate = next == .running && phase != .running
        phase = next
        self.target = target
        self.scale = scale
        let inset = min(2, min(target.width, target.height) / 4)
        let box = target.insetBy(dx: inset, dy: inset)
        let length = min(16, min(box.width, box.height) / 3)
        let path = CGMutablePath()
        for (x, dx) in [(box.minX, length), (box.maxX, -length)] {
            for (y, dy) in [(box.minY, length), (box.maxY, -length)] {
                path.move(to: CGPoint(x: x + dx, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + dy))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        corners.frame = bounds
        corners.path = path
        corners.lineWidth = min(3, max(1, inset * 1.5))
        corners.strokeColor = (next == .running ? red : next == .paused ? NSColor.systemOrange : recordingSelectionColor).cgColor
        rings.frame = bounds
        CATransaction.commit()
        if next != .running { clearAnimations() }
        if animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.35
            pulse.duration = 0.9
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            corners.add(pulse, forKey: "breathing")
        }
        needsDisplay = true
    }

    func clearAnimations() {
        corners.removeAllAnimations()
        rings.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    func click(at point: CGPoint) {
        guard phase == .running, target.contains(point) else { return }
        let circle = CAShapeLayer()
        circle.bounds = CGRect(x: 0, y: 0, width: 36, height: 36)
        circle.position = point
        circle.path = CGPath(ellipseIn: circle.bounds.insetBy(dx: 1, dy: 1), transform: nil)
        circle.strokeColor = NSColor.white.cgColor
        circle.fillColor = NSColor.white.withAlphaComponent(0.14).cgColor
        circle.lineWidth = 2
        circle.shadowOpacity = 0.45
        circle.shadowRadius = 2
        circle.shadowOffset = .zero
        let expand = CABasicAnimation(keyPath: "transform.scale")
        expand.fromValue = 0.4; expand.toValue = 1.35
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1; fade.toValue = 0
        let ripple = CAAnimationGroup()
        ripple.animations = [expand, fade]
        ripple.duration = 0.38
        CATransaction.begin()
        CATransaction.setCompletionBlock { circle.removeFromSuperlayer() }
        rings.addSublayer(circle)
        circle.add(ripple, forKey: "click")
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let phase else { return }
        switch phase {
        case .running, .paused: return
        case .setup, .countdown:
            let shade = NSBezierPath(rect: bounds)
            shade.appendRect(target)
            shade.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.48).setFill()
            shade.fill()
            recordingSelectionColor.setStroke()
            NSBezierPath(rect: target.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
        if case let .countdown(number) = phase {
            let center = CGPoint(x: target.midX, y: target.midY)
            let circle = CGRect(x: center.x - 42, y: center.y - 42, width: 84, height: 84)
            NSColor(white: 0.08, alpha: 0.9).setFill()
            NSBezierPath(ovalIn: circle).fill()
            let digit = NSAttributedString(string: String(number), attributes: SafeDrawingFont.attributes(
                font: SafeDrawingFont.monospacedDigitSystem(ofSize: 48, weight: .semibold),
                foregroundColor: NSColor.white
            ))
            digit.draw(at: CGPoint(x: center.x - digit.size().width / 2, y: center.y - digit.size().height / 2))
        } else {
            let (w, h) = RecordingScope.videoDimensions(target.size, scale: scale)
            let text = NSAttributedString(string: "\(w) × \(h)", attributes: SafeDrawingFont.attributes(
                font: SafeDrawingFont.monospacedDigitSystem(ofSize: 11, weight: .semibold),
                foregroundColor: NSColor.white
            ))
            let size = CGSize(width: text.size().width + 12, height: text.size().height + 4)
            let box = CaptureGeometry.inside(CGRect(origin: CGPoint(x: target.minX, y: target.maxY + 2), size: size), bounds)
            recordingSelectionColor.setFill()
            NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
            text.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 2))
        }
    }
}
