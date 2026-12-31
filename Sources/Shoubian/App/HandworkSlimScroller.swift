import AppKit
import ObjectiveC
import SwiftUI

/// 轻量无轨悬浮滚动条：静止时自动隐藏，滑动或悬停时平滑浮现纤细胶囊滑块，完全不占用内容区域宽度。
final class HandworkSlimScroller: NSScroller {
    private enum RevealState {
        case hidden
        case visible
        case fadingOut
    }

    private var revealState: RevealState = .hidden
    private var hovered = false
    private var dragging = false
    private var liveScrollActive = false
    private var tracking: NSTrackingArea?
    private var hideWorkItem: DispatchWorkItem?

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        8
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureInitialState()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureInitialState()
    }

    private func configureInitialState() {
        wantsLayer = true
        scrollerStyle = .overlay
        alphaValue = 0
        revealState = .hidden
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if revealState == .hidden && !hovered && !dragging {
            alphaValue = 0
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if revealState == .hidden && !hovered && !dragging {
            alphaValue = 0
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // 直接接管绘制，避免系统在悬浮模式下依赖私有 NSScrollerImp 跳过 drawKnob 或绘出粗重默认轨道。
        drawKnob()
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        // 保持滑槽完全透明，不绘制系统默认的白底/灰底边框槽，避免割裂界面。
    }

    override func drawKnob() {
        guard knobProportion > 0.001, knobProportion < 0.999 else { return }
        if revealState == .hidden && !hovered && !dragging {
            if alphaValue > 0 { alphaValue = 0 }
            return
        }

        let vertical = bounds.height >= bounds.width
        let emphasized = hovered || dragging
        let thickness: CGFloat = emphasized ? 5.5 : 3.5
        let edgeInset: CGFloat = 2.0
        let endInset: CGFloat = 3.0
        let systemKnob = rect(for: .knob)
        let pill: NSRect

        if vertical {
            let trackHeight = max(1, bounds.height - endInset * 2)
            let computedHeight = max(20, trackHeight * CGFloat(knobProportion))
            let rawHeight = (systemKnob.height > 4) ? max(20, systemKnob.height - 4) : computedHeight
            let height = min(trackHeight, rawHeight)
            let travel = max(0, trackHeight - height)
            let computedY = endInset + travel * CGFloat(max(0, min(1, doubleValue)))
            let y = (systemKnob.height > 4)
                ? min(max(systemKnob.minY + 2, endInset), bounds.maxY - endInset - height)
                : computedY
            let width = min(thickness, max(3, bounds.width - edgeInset))
            let x = max(bounds.minX + 0.5, bounds.maxX - width - edgeInset)
            pill = NSRect(x: x, y: y, width: width, height: height)
        } else {
            let trackWidth = max(1, bounds.width - endInset * 2)
            let computedWidth = max(20, trackWidth * CGFloat(knobProportion))
            let rawWidth = (systemKnob.width > 4) ? max(20, systemKnob.width - 4) : computedWidth
            let width = min(trackWidth, rawWidth)
            let travel = max(0, trackWidth - width)
            let computedX = endInset + travel * CGFloat(max(0, min(1, doubleValue)))
            let x = (systemKnob.width > 4)
                ? min(max(systemKnob.minX + 2, endInset), bounds.maxX - endInset - width)
                : computedX
            let height = min(thickness, max(3, bounds.height - edgeInset))
            let y = max(bounds.minY + 0.5, bounds.maxY - height - edgeInset)
            pill = NSRect(x: x, y: y, width: width, height: height)
        }

        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color = isDark
            ? NSColor(white: 1, alpha: emphasized ? 0.50 : 0.30)
            : NSColor(white: 0, alpha: emphasized ? 0.44 : 0.26)
        color.setFill()
        let radius = min(pill.width, pill.height) / 2
        NSBezierPath(roundedRect: pill, xRadius: radius, yRadius: radius).fill()
    }

    /// 滚动触发时平滑显现轻量滑块，并在停止滚动后自动淡出隐藏。
    func revealTemporarily(autoHideAfter delay: TimeInterval = 0.78) {
        if let scrollView = enclosingScrollView, (bounds.width < 1 || bounds.height < 1 || knobProportion <= 0) {
            scrollView.tile()
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        guard !isHidden, knobProportion < 0.999 else {
            hideImmediately()
            return
        }
        hideWorkItem?.cancel()
        hideWorkItem = nil

        let needsFadeIn = (revealState != .visible || alphaValue < 0.98)
        revealState = .visible
        needsDisplay = true

        if needsFadeIn {
            let duration: TimeInterval = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12
            if duration == 0 {
                alphaValue = 1
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = duration
                    context.allowsImplicitAnimation = true
                    self.animator().alphaValue = 1
                }
            }
        }

        if !hovered && !dragging && !liveScrollActive {
            scheduleFadeOut(after: delay)
        }
    }

    /// 标记系统连续滚动手势状态，避免手势进行中途提前淡出。
    func setLiveScrollActive(_ active: Bool) {
        liveScrollActive = active
        if !active && revealState == .visible && !hovered && !dragging {
            scheduleFadeOut(after: 0.72)
        }
    }

    private func scheduleFadeOut(after delay: TimeInterval) {
        hideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.beginFadeOut()
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func beginFadeOut() {
        hideWorkItem = nil
        guard !hovered && !dragging && !liveScrollActive else { return }
        revealState = .fadingOut
        let duration: TimeInterval = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.30
        if duration == 0 {
            revealState = .hidden
            alphaValue = 0
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.allowsImplicitAnimation = true
            self.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.revealState == .fadingOut else { return }
                self.revealState = .hidden
                self.alphaValue = 0
            }
        })
    }

    private func hideImmediately() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        revealState = .hidden
        alphaValue = 0
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        if !isHidden && knobProportion < 0.999 {
            revealTemporarily()
        } else {
            needsDisplay = true
        }
        super.mouseEntered(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
        if !dragging && !liveScrollActive && revealState == .visible {
            scheduleFadeOut(after: 0.55)
        }
        super.mouseExited(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard !isHidden && knobProportion < 0.999 else {
            super.mouseDown(with: event)
            return
        }
        dragging = true
        hideWorkItem?.cancel()
        hideWorkItem = nil
        revealState = .visible
        alphaValue = 1
        needsDisplay = true
        super.mouseDown(with: event)
        dragging = false
        needsDisplay = true
        if !hovered && !liveScrollActive {
            scheduleFadeOut(after: 0.65)
        }
    }

    deinit {
        hideWorkItem?.cancel()
    }
}

// ── 单个滚动视图的滑动监听与自动隐藏绑定器 ──

@MainActor
private final class HandworkScrollFadeBinding: NSObject {
    private weak var scrollView: NSScrollView?
    private var lastOrigin: CGPoint
    private var observers: [NSObjectProtocol] = []

    init(scrollView: NSScrollView) {
        self.scrollView = scrollView
        self.lastOrigin = scrollView.contentView.bounds.origin
        super.init()

        let clipView = scrollView.contentView
        clipView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default

        observers.append(
            center.addObserver(forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleBoundsDidChange()
                }
            }
        )
        observers.append(
            center.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: scrollView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleLiveScrollStateChanged(active: true)
                }
            }
        )
        observers.append(
            center.addObserver(forName: NSScrollView.didLiveScrollNotification, object: scrollView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleBoundsDidChange()
                }
            }
        )
        observers.append(
            center.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: scrollView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleLiveScrollStateChanged(active: false)
                }
            }
        )
    }

    private func handleBoundsDidChange() {
        guard let scrollView else { return }
        let current = scrollView.contentView.bounds.origin
        let dx = abs(current.x - lastOrigin.x)
        let dy = abs(current.y - lastOrigin.y)
        lastOrigin = current

        guard dx > 0.5 || dy > 0.5 else { return }
        // 若滚动视图在创建后才动态开启滚动条，此处按需补装轻量滑块并强制悬浮样式。
        HandworkSlimScrollInstaller.ensureScrollers(on: scrollView)

        if dy > 0.5, let vertical = scrollView.verticalScroller as? HandworkSlimScroller {
            vertical.revealTemporarily()
        }
        if dx > 0.5, let horizontal = scrollView.horizontalScroller as? HandworkSlimScroller {
            horizontal.revealTemporarily()
        }
    }

    private func handleLiveScrollStateChanged(active: Bool) {
        guard let scrollView else { return }
        HandworkSlimScrollInstaller.ensureScrollers(on: scrollView)
        (scrollView.verticalScroller as? HandworkSlimScroller)?.setLiveScrollActive(active)
        (scrollView.horizontalScroller as? HandworkSlimScroller)?.setLiveScrollActive(active)
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

// ── 全局安全的轻量滚动条安装器与窗口监控 ──

/// 只作用于应用自身窗口内的滚动视图，避开系统文件面板与状态栏窗口，安全统一全应用隐藏式轻量滚动条。
@MainActor
enum HandworkSlimScrollInstaller {
    private static var bindingKey: UInt8 = 0
    private static var windowMonitoringStarted = false
    private static var windowObservers: [NSObjectProtocol] = []
    private static var pendingGlobalSweep = false

    /// 判断目标窗口是否为系统内置面板或状态栏窗口（严禁干预其内部视图）。
    private static func isExcludedWindow(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        if window is NSOpenPanel || window is NSSavePanel || window is NSColorPanel || window is NSFontPanel {
            return true
        }
        let className = NSStringFromClass(type(of: window))
        if className.contains("StatusBar") || className.contains("Remote") {
            return true
        }
        return false
    }

    /// 启动应用级窗口与系统滚动条偏好变更监听，防止外接鼠标插拔或弹出新弹窗后回退为粗大经典滑槽。
    static func startWindowMonitoring() {
        guard !windowMonitoringStarted else { return }
        windowMonitoringStarted = true

        let center = NotificationCenter.default
        let windowNames: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didResizeNotification
        ]
        for name in windowNames {
            windowObservers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { notification in
                    let window = notification.object as? NSWindow
                    MainActor.assumeIsolated {
                        guard let window, !isExcludedWindow(window), let contentView = window.contentView else { return }
                        applyRecursively(in: contentView)
                    }
                }
            )
        }

        windowObservers.append(
            center.addObserver(forName: NSPopover.didShowNotification, object: nil, queue: .main) { notification in
                let popover = notification.object as? NSPopover
                MainActor.assumeIsolated {
                    guard let view = popover?.contentViewController?.view else { return }
                    applyRecursively(in: view)
                }
            }
        )

        windowObservers.append(
            center.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    scheduleSweepAllAppWindows()
                }
            }
        )
    }

    private static func scheduleSweepAllAppWindows() {
        guard !pendingGlobalSweep else { return }
        pendingGlobalSweep = true
        DispatchQueue.main.async {
            pendingGlobalSweep = false
            for window in NSApp.windows where !isExcludedWindow(window) {
                if let contentView = window.contentView {
                    applyRecursively(in: contentView)
                }
            }
        }
    }

    /// 将单个滚动视图配置为无轨悬浮样式，并绑定滑动显现/静止自动隐藏控制器。
    static func apply(to scrollView: NSScrollView) {
        guard !isExcludedWindow(scrollView.window) else { return }
        startWindowMonitoring()
        ensureScrollers(on: scrollView)
        if objc_getAssociatedObject(scrollView, &bindingKey) == nil {
            let binding = HandworkScrollFadeBinding(scrollView: scrollView)
            objc_setAssociatedObject(scrollView, &bindingKey, binding, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }

    /// 确保目标滚动视图始终使用悬浮模式与纤细无轨滑块（幂等、极低开销）。
    fileprivate static func ensureScrollers(on scrollView: NSScrollView) {
        guard !isExcludedWindow(scrollView.window) else { return }
        var didChange = false

        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
            didChange = true
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
            didChange = true
        }
        if scrollView.hasVerticalScroller, !(scrollView.verticalScroller is HandworkSlimScroller) {
            let previous = scrollView.verticalScroller
            let slim = HandworkSlimScroller(frame: previous?.frame ?? .zero)
            if let previous {
                slim.controlSize = previous.controlSize
                slim.isHidden = previous.isHidden
                slim.knobProportion = previous.knobProportion
                slim.doubleValue = previous.doubleValue
            }
            scrollView.verticalScroller = slim
            didChange = true
        }
        if scrollView.hasHorizontalScroller, !(scrollView.horizontalScroller is HandworkSlimScroller) {
            let previous = scrollView.horizontalScroller
            let slim = HandworkSlimScroller(frame: previous?.frame ?? .zero)
            if let previous {
                slim.controlSize = previous.controlSize
                slim.isHidden = previous.isHidden
                slim.knobProportion = previous.knobProportion
                slim.doubleValue = previous.doubleValue
            }
            scrollView.horizontalScroller = slim
            didChange = true
        }

        if didChange {
            scrollView.tile()
            scrollView.reflectScrolledClipView(scrollView.contentView)
            scrollView.needsLayout = true
            scrollView.documentView?.needsLayout = true
            scrollView.superview?.needsLayout = true
        }
    }

    /// 向上检查包裹自身的外层滚动视图，并向下递归巡检整个子树中的全部滚动视图。
    static func applyRecursively(in rootView: NSView) {
        guard !isExcludedWindow(rootView.window) else { return }
        var ancestor = rootView.superview
        while let current = ancestor {
            if let scroll = current as? NSScrollView {
                apply(to: scroll)
            }
            ancestor = current.superview
        }
        sweepSubtree(rootView)
    }

    private static func sweepSubtree(_ view: NSView) {
        if let scroll = view as? NSScrollView {
            apply(to: scroll)
        }
        for subview in view.subviews {
            sweepSubtree(subview)
        }
    }
}

// ── SwiftUI 视图轻量滚动条接入修饰器 ──

private struct HandworkSlimScrollAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> AnchorView {
        AnchorView()
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        nsView.scheduleSweep()
    }

    final class AnchorView: NSView {
        private var sweepScheduled = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleSweep()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            scheduleSweep()
        }

        func scheduleSweep() {
            guard !sweepScheduled else { return }
            sweepScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sweepScheduled = false
                if let contentView = self.window?.contentView {
                    HandworkSlimScrollInstaller.applyRecursively(in: contentView)
                } else {
                    HandworkSlimScrollInstaller.applyRecursively(in: self)
                }
            }
        }
    }
}

extension View {
    /// 为当前视图及所在窗口内的所有滚动区域统一启用隐藏式轻量悬浮滚动条。
    func handworkSlimScrollbars() -> some View {
        background(
            HandworkSlimScrollAnchor()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
    }
}
