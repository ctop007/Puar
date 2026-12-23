import AppKit
import SwiftUI

/// 判断鼠标操作是否属于划词、双击选词或按住 Shift 扩选等选区手势。
struct SelectionGestureTracker {
    static let minimumDragDistance: CGFloat = 5
    private var downPoint: CGPoint?
    private var maxDistance: CGFloat = 0
    private var initialWindowFrame: CGRect?

    mutating func mouseDown(at point: CGPoint, windowFrame: CGRect? = nil) {
        downPoint = point
        maxDistance = 0
        initialWindowFrame = windowFrame
    }

    mutating func mouseDragged(at point: CGPoint) {
        guard let downPoint else { return }
        let distance = hypot(point.x - downPoint.x, point.y - downPoint.y)
        if distance > maxDistance {
            maxDistance = distance
        }
    }

    mutating func mouseUp(at point: CGPoint, clickCount: Int, modifiers: NSEvent.ModifierFlags) -> SelectionGestureContext? {
        defer {
            downPoint = nil
            maxDistance = 0
            initialWindowFrame = nil
        }
        guard let downPoint else { return nil }
        let distance = max(maxDistance, hypot(point.x - downPoint.x, point.y - downPoint.y))
        let triggered = clickCount >= 2 || distance >= Self.minimumDragDistance || modifiers.contains(.shift)
        guard triggered else { return nil }
        return SelectionGestureContext(
            downPoint: downPoint,
            upPoint: point,
            clickCount: clickCount,
            modifiers: modifiers,
            initialWindowFrame: initialWindowFrame
        )
    }

    mutating func reset() {
        downPoint = nil
        maxDistance = 0
        initialWindowFrame = nil
    }
}

/// 选中文字后在光标旁展示的轻量化非激活翻译图标控制器。
@MainActor
final class SelectionActionButton {
    nonisolated static let buttonSize = CGSize(width: 30, height: 30)
    private static let detectionDelay: Duration = .milliseconds(90)
    private static let autoHideDelay: Duration = .milliseconds(4500)
    private static let hoverLeaveHideDelay: Duration = .milliseconds(1200)

    private let isTrusted: () -> Bool
    private let frontmostApp: () -> NSRunningApplication?
    private let isBusyCapturing: () -> Bool
    private let readSelection: @MainActor (NSRunningApplication, SelectionGestureContext) async -> DetectedSelection?
    private let onTrigger: (NSRunningApplication, DetectedSelection, CGPoint) -> Void

    private var enabled = false
    private var tracker = SelectionGestureTracker()
    private var downInOwnWindow = false
    private var monitors = [Any]()
    private var observers = [NSObjectProtocol]()
    private var detectTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var hovering = false

    private(set) var panel: NSPanel?
    private(set) var activeSelection: DetectedSelection?
    private(set) var activeApp: NSRunningApplication?
    private(set) var activePointer: CGPoint = .zero

    init(
        isTrusted: (() -> Bool)? = nil,
        frontmostApp: (() -> NSRunningApplication?)? = nil,
        isBusyCapturing: (() -> Bool)? = nil,
        readSelection: (@MainActor (NSRunningApplication, SelectionGestureContext) async -> DetectedSelection?)? = nil,
        onTrigger: @escaping (NSRunningApplication, DetectedSelection, CGPoint) -> Void
    ) {
        self.isTrusted = isTrusted ?? { AXIsProcessTrusted() }
        self.frontmostApp = frontmostApp ?? { NSWorkspace.shared.frontmostApplication }
        self.isBusyCapturing = isBusyCapturing ?? { false }
        self.readSelection = readSelection ?? { app, gesture in
            SelectionReader.passiveSelection(in: app, points: [gesture.upPoint, gesture.midPoint])
        }
        self.onTrigger = onTrigger
    }

    func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        if enabled {
            startMonitoring()
            SelectionReader.prepareAccessibility(for: frontmostApp())
        } else {
            stopMonitoring()
            dismiss()
        }
    }

    /// 在屏幕安全区内计算光标旁的浮标位置，避免越界或遮挡光标热点。
    static func frame(near pointer: CGPoint, visible: CGRect, size: CGSize = buttonSize) -> CGRect {
        let area = visible.insetBy(dx: 6, dy: 6)
        let width = min(size.width, area.width)
        let height = min(size.height, area.height)

        var x = pointer.x + 10
        if x + width > area.maxX {
            x = pointer.x - width - 10
        }
        x = min(max(x, area.minX), area.maxX - width)

        var y = pointer.y - height - 10
        if y < area.minY {
            y = pointer.y + 14
        }
        y = min(max(y, area.minY), area.maxY - height)

        return CGRect(x: x, y: y, width: width, height: height)
    }

    func present(app: NSRunningApplication, selection: DetectedSelection, pointer: CGPoint, screens: [ClipScreen] = ClipScreen.connected) {
        guard !isBusyCapturing() else { return }
        guard let screen = ClipAnchor.resolve(caret: nil, selectionLength: nil, pointer: pointer, screens: screens)?.screen else { return }
        detectTask?.cancel()
        detectTask = nil
        hideTask?.cancel()
        hideTask = nil
        hovering = false
        activeApp = app
        activeSelection = selection
        activePointer = pointer

        let targetFrame = Self.frame(near: pointer, visible: screen.visible, size: Self.buttonSize)
        let window = panel ?? makePanel(frame: targetFrame)
        if panel == nil { panel = window }
        let view = SelectionActionIconView(
            onHover: { [weak self] inside in
                self?.setHovering(inside)
            },
            onTap: { [weak self] in
                self?.trigger()
            }
        )
        let host = SelectionActionHostingView(rootView: view)
        host.safeAreaRegions = []
        host.sizingOptions = []
        window.contentView = host
        window.alphaValue = 1
        window.setFrame(targetFrame, display: false)
        window.orderFrontRegardless()
        scheduleAutoHide(after: Self.autoHideDelay)
    }

    func trigger() {
        guard let app = activeApp, let selection = activeSelection else {
            dismiss()
            return
        }
        let pointer = activePointer
        dismiss()
        onTrigger(app, selection, pointer)
    }

    func dismiss() {
        detectTask?.cancel()
        detectTask = nil
        hideTask?.cancel()
        hideTask = nil
        hovering = false
        activeApp = nil
        activeSelection = nil
        if let panel {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
        panel = nil
    }

    private func setHovering(_ inside: Bool) {
        guard panel != nil, hovering != inside else { return }
        hovering = inside
        if inside {
            hideTask?.cancel()
            hideTask = nil
            panel?.alphaValue = 1
        } else {
            scheduleAutoHide(after: Self.hoverLeaveHideDelay)
        }
    }

    private func scheduleAutoHide(after delay: Duration) {
        hideTask?.cancel()
        guard let targetPanel = panel else { return }
        hideTask = Task { [weak self, weak targetPanel] in
            do { try await Task.sleep(for: delay) }
            catch { return }
            guard let self, let targetPanel, self.panel === targetPanel, !self.hovering else { return }
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if !reduceMotion {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.16
                    targetPanel.animator().alphaValue = 0
                }
            }
            guard self.panel === targetPanel, !self.hovering else {
                targetPanel.alphaValue = 1
                return
            }
            self.dismiss()
        }
    }

    private func makePanel(frame: CGRect) -> NSPanel {
        let panel = SelectionActionPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.title = "翻译选中文字"
        panel.setAccessibilityLabel("翻译选中文字")
        return panel
    }

    private func pointInOwnWindow(_ point: CGPoint) -> Bool {
        NSApp.windows.contains { $0.isVisible && $0.frame.contains(point) }
    }

    private func pointInActionPanel(_ point: CGPoint) -> Bool {
        guard let panel, panel.isVisible else { return false }
        return panel.frame.contains(point)
    }

    private func startMonitoring() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleGlobalEvent(event) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown], handler: { [weak self] event in
            guard let self else { return event }
            if event.window !== self.panel {
                self.detectTask?.cancel()
                self.detectTask = nil
                self.dismiss()
            }
            return event
        }) {
            monitors.append(local)
        }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.tracker.reset()
                self?.dismiss()
                SelectionReader.prepareAccessibility(for: app)
            }
        })
        observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tracker.reset()
                self?.dismiss()
            }
        })
    }

    private func stopMonitoring() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
        tracker.reset()
    }

    private func handleGlobalEvent(_ event: NSEvent) {
        let point = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown:
            if pointInActionPanel(point) { return }
            detectTask?.cancel()
            detectTask = nil
            dismiss()
            downInOwnWindow = pointInOwnWindow(point)
            if downInOwnWindow {
                tracker.reset()
            } else {
                let app = frontmostApp()
                SelectionReader.prepareAccessibility(for: app)
                let windowFrame = app.flatMap { current -> CGRect? in
                    guard current != .current else { return nil }
                    return SelectionReader.frontWindowFrame(pid: current.processIdentifier)
                }
                tracker.mouseDown(at: point, windowFrame: windowFrame)
            }
        case .leftMouseDragged:
            if !downInOwnWindow {
                tracker.mouseDragged(at: point)
            }
        case .leftMouseUp:
            let startedInside = downInOwnWindow
            downInOwnWindow = false
            let gesture = startedInside ? nil : tracker.mouseUp(at: point, clickCount: event.clickCount, modifiers: event.modifierFlags)
            guard let gesture, !pointInOwnWindow(point), !isBusyCapturing(), isTrusted(),
                  let app = frontmostApp(), app != .current else { return }
            scheduleDetection(for: app, gesture: gesture)
        case .rightMouseDown, .otherMouseDown, .keyDown:
            tracker.reset()
            detectTask?.cancel()
            detectTask = nil
            dismiss()
        case .scrollWheel:
            if hypot(event.scrollingDeltaX, event.scrollingDeltaY) > 1.5 {
                detectTask?.cancel()
                detectTask = nil
                dismiss()
            }
        default:
            break
        }
    }

    private func scheduleDetection(for app: NSRunningApplication, gesture: SelectionGestureContext) {
        detectTask?.cancel()
        let pid = app.processIdentifier
        detectTask = Task { [weak self] in
            do { try await Task.sleep(for: Self.detectionDelay) }
            catch { return }
            guard let self, !Task.isCancelled, self.enabled, !self.isBusyCapturing(), self.isTrusted(),
                  let current = self.frontmostApp(), current.processIdentifier == pid, current.isActive else { return }
            guard let selection = await self.readSelection(current, gesture),
                  !Task.isCancelled, self.enabled, !self.isBusyCapturing(), self.isTrusted(),
                  let latest = self.frontmostApp(), latest.processIdentifier == pid, latest.isActive else { return }
            self.present(app: latest, selection: selection, pointer: gesture.upPoint)
        }
    }
}

private final class SelectionActionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class SelectionActionHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct SelectionActionIconView: View {
    let onHover: (Bool) -> Void
    let onTap: () -> Void
    @State private var hovered = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: onTap) {
            Image(systemName: "character.bubble.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(HandworkStyle.inkAccent)
                .frame(width: SelectionActionButton.buttonSize.width, height: SelectionActionButton.buttonSize.height)
                .background(hovered ? HandworkStyle.softAccent : HandworkStyle.surfaceElevated, in: shape)
                .overlay {
                    shape.strokeBorder(
                        hovered ? HandworkStyle.accent.opacity(0.6) : HandworkStyle.strokeStrong,
                        lineWidth: HandworkStyle.hairline(scale)
                    )
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovered = inside
            onHover(inside)
        }
        .accessibilityLabel("翻译选中文字")
        .help("翻译选中文字")
    }
}
