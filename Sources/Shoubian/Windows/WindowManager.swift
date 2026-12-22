import AppKit
import Combine
import SwiftUI

struct WindowDrag {
    private(set) var start: CGRect
    let down: CGPoint
    private(set) var moved = false
    private(set) var display: WindowDisplay?
    private(set) var edge: WindowCommand?
    private var sample: (pointer: CGPoint, frame: CGRect)?

    init(start: CGRect, down: CGPoint) {
        self.start = start
        self.down = down
    }

    static func startFrame(at point: CGPoint, reported: CGRect, focusedFrame: @autoclosure () -> CGRect?) -> CGRect? {
        // 点击命中窗口，但快照尚未覆盖该点时，才向目标应用核对位置。
        guard let frame = reported.contains(point) ? reported : focusedFrame(), frame.contains(point),
              point.y <= frame.minY + 56 else { return nil }
        return frame
    }

    var tile: CGRect? {
        guard let display, let edge else { return nil }
        return edge.destination(for: start, screens: [display.visibleArea], original: nil)
    }

    func hasTravelled(to point: CGPoint) -> Bool {
        moved || hypot(point.x - down.x, point.y - down.y) >= 4
    }

    mutating func update(at point: CGPoint, windowFrame: CGRect?, displays: [WindowDisplay]) {
        if !moved {
            guard let frame = windowFrame else { return }
            func sameSize(as earlier: CGRect) -> Bool {
                abs(frame.width - earlier.width) <= 1 && abs(frame.height - earlier.height) <= 1
            }
            func followsPointer(from earlier: CGRect, pointer: CGPoint) -> Bool {
                guard sameSize(as: earlier) else { return false }
                let dx = point.x - pointer.x, dy = point.y - pointer.y
                let distance = hypot(dx, dy)
                guard distance >= 4 else { return false }
                let wx = frame.minX - earlier.minX, wy = frame.minY - earlier.minY
                // 窗口位置可能晚到数帧，位移落在鼠标已走过的线段上即可。
                let progress = (wx * dx + wy * dy) / distance
                let fraction = min(1, progress / distance)
                return progress >= 4 && hypot(wx - dx * fraction, wy - dy * fraction) <= min(24, progress / 2)
            }
            let followsSample = sample.map { followsPointer(from: $0.frame, pointer: $0.pointer) } ?? false
            guard followsPointer(from: start, pointer: down) || followsSample else {
                // 刚贴靠时，首个快照可能仍含旧位置或尺寸。须再看到两个同尺寸快照随鼠标平移。
                if frame != sample?.frame { sample = (point, frame) }
                return
            }
            if !sameSize(as: start) { start.size = frame.size }
            moved = true
        }
        let next = WindowDisplay.containing(point, in: displays)
        edge = next.flatMap { WindowCommand.edge(at: point, in: $0.bounds, retaining: $0 == display ? edge : nil) }
        display = next
    }
}

@MainActor
final class WindowManager: ObservableObject {
    private let defaults: UserDefaults
    @Published var dragEnabled: Bool {
        didSet { defaults.set(dragEnabled, forKey: "windows.drag"); updateMonitors() }
    }
    @Published var restoreOnDrag: Bool {
        didSet { defaults.set(restoreOnDrag, forKey: "windows.unsnap") }
    }
    var onIgnoredChange: (() -> Void)?
    @Published private(set) var ignored: [String: String] {
        didSet { defaults.set(ignored, forKey: "windows.ignored"); onIgnoredChange?() }
    }
    var enabled = false {
        didSet {
            if !enabled { feedback.dismiss() }
            updateMonitors()
        }
    }
    @Published private(set) var originals: [ManagedWindow: CGRect] = [:]
    private var history: [ManagedWindow] = []
    private var closedWindows: AnyCancellable?
    private let feedback = WindowCommandFeedback()
    private var monitor: WindowMouseMonitor?
    private var pendingDrop: Task<Void, Never>?
    private var preview: SnapPreviewPanel?
    private var previewReleaseTask: Task<Void, Never>?
    private var previewTarget: (tile: CGRect, command: WindowCommand)?
    private struct Drag {
        let number: CGWindowID
        let pid: pid_t
        var gesture: WindowDrag
    }
    private var drag: Drag?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        dragEnabled = defaults.object(forKey: "windows.drag") as? Bool ?? true
        restoreOnDrag = defaults.object(forKey: "windows.unsnap") as? Bool ?? true
        ignored = defaults.dictionary(forKey: "windows.ignored") as? [String: String] ?? [:]
        // 复用同一个窗口对象时不能沿用上次关闭前的位置，也不能因还原记录长期持有已关窗口。
        closedWindows = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification).sink { [weak self] note in
            guard let self, let window = note.object as? NSWindow, originals[.local(window)] != nil else { return }
            forget(.local(window))
        }
    }

    func ignore(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier else { return }
        ignored[id] = app.localizedName ?? id
    }

    func include(_ id: String) { ignored.removeValue(forKey: id) }

    func hasHistory(in app: NSRunningApplication) -> Bool {
        // 展示菜单时不主动向外部应用索取窗口信息。实际执行还原时再验证前台窗口。
        originals.keys.contains { $0.belongs(to: app) }
    }

    func perform(_ command: WindowCommand, on app: NSRunningApplication?) {
        guard enabled else { return }
        endDrag()
        feedback.dismiss()
        guard let app, !app.isTerminated, !app.isHidden else { feedback.show(.noWindow); return }
        guard ignored[app.bundleIdentifier ?? ""] == nil else { return }
        guard let front = NSWorkspace.shared.frontmostApplication, front == app || front == .current else {
            feedback.show(.changed); return
        }
        if app != .current && !AXIsProcessTrusted() { PermissionState.openAccessibilitySettings(); return }
        guard let window = ManagedWindow.focused(in: app) else { feedback.show(.noWindow); return }
        if let issue = execute(command, on: window, screens: WindowCoordinates.visibleAreas) { feedback.show(issue) }
    }

    func execute(_ command: WindowCommand, on window: ManagedWindow, screens: [CGRect]) -> WindowCommandIssue? {
        if command.changesDisplay && screens.filter(\.isWindowArea).count < 2 { return .oneScreen }
        if command == .restore && originals[window] == nil { return .noOriginal }
        guard let frame = window.frame,
              let target = command.destination(for: frame, screens: screens, original: originals[window]) else {
            return .noWindow
        }
        let fitted: CGRect
        if command.changesDisplay && frame.size != target.size && !window.allowsResize,
           let index = WindowCommand.screenIndex(for: target, in: screens) {
            // 固定尺寸的窗口可以移动。换屏时沿用其原始大小，尽量保持同一对齐方式。
            fitted = ManagedWindow.align(target, size: frame.size, within: screens[index])
        } else {
            fitted = window.constrained(target, within: screens)
        }
        guard apply(fitted, to: window, current: frame, original: frame) else { return .notResizable }
        if command == .restore { forget(window) }
        return nil
    }

    private func forget(_ window: ManagedWindow) {
        originals.removeValue(forKey: window)
        history.removeAll { $0 == window }
    }

    private func apply(_ target: CGRect, to window: ManagedWindow, current: CGRect, original: CGRect) -> Bool {
        let success = target == current || window.apply(target, from: current)
        // 系统已完成贴靠或目标应用只接受部分修改时，也要保留拖动前的位置。
        let changed = success ? target != original : (window.frame.map { $0 != current } ?? false)
        if originals[window] == nil, changed {
            if history.count >= 128, let oldest = history.first { forget(oldest) }
            history.append(window)
            originals[window] = original
        }
        return success
    }

    private func updateMonitors() {
        guard enabled && dragEnabled else {
            monitor = nil
            endDrag()
            return
        }
        if monitor == nil {
            monitor = WindowMouseMonitor { [weak self] type, point, clicks in self?.mouse(type, at: point, clicks: clicks) }
        }
    }

    private func endDrag() {
        pendingDrop?.cancel()
        pendingDrop = nil
        drag = nil
        hidePreview()
    }

    private func windowInfo(_ number: CGWindowID) -> (pid: pid_t, frame: CGRect)? {
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]],
              let row = rows.first, let pid = row[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { return nil }
        return (pid, frame)
    }

    private func mouse(_ type: CGEventType, at point: CGPoint, clicks: Int64) {
        switch type {
        case .leftMouseDown:
            endDrag()
            guard clicks <= 1 else { return }
            let location = WindowCoordinates.flip(CGRect(origin: point, size: .zero)).origin
            let number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
            guard number > 0, let id = CGWindowID(exactly: number), let info = windowInfo(id),
                  let frame = WindowDrag.startFrame(at: point, reported: info.frame, focusedFrame: focusedFrame(of: info.pid))
            else { return }
            if info.pid == ProcessInfo.processInfo.processIdentifier {
                guard let window = NSApp.windows.first(where: { $0.windowNumber == number }),
                      ManagedWindow.eligible(window), window.styleMask.contains(.resizable) else { return }
            }
            drag = Drag(number: id, pid: info.pid, gesture: WindowDrag(start: frame, down: point))
        case .leftMouseDragged:
            guard var session = drag, session.gesture.hasTravelled(to: point) else { return }
            guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == session.pid,
                  ignored[app.bundleIdentifier ?? ""] == nil, app == .current || AXIsProcessTrusted() else {
                hidePreview()
                return
            }
            let info = session.gesture.moved ? nil : windowInfo(session.number)
            let frame = info?.pid == session.pid ? info?.frame : nil
            session.gesture.update(at: point, windowFrame: frame, displays: WindowCoordinates.displays)
            drag = session
            if let tile = session.gesture.tile, let edge = session.gesture.edge, let display = session.gesture.display {
                if app == .current, let window = NSApp.windows.first(where: { $0.windowNumber == Int(session.number) }) {
                    showPreview(ManagedWindow.local(window).constrained(tile, within: [display.visibleArea]), command: edge)
                } else { showPreview(tile, command: edge) }
            } else { hidePreview() }
        case .leftMouseUp:
            let released = drag
            endDrag()
            guard let released, released.gesture.hasTravelled(to: point) else { return }
            // 先让目标应用结束标题栏跟踪，再等窗口服务器与辅助功能接口对同一窗口报出一致的位置。
            pendingDrop = Task { [weak self] in
                var session = released
                let deadline = ContinuousClock.now + .milliseconds(250)
                for delay in [0, 16, 32, 64, 96] {
                    if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                    guard !Task.isCancelled, ContinuousClock.now < deadline, let self else { return }
                    if self.finishDrop(&session, at: point) { return }
                }
            }
        default:
            endDrag()
        }
    }

    private func focusedFrame(of pid: pid_t) -> CGRect? {
        guard let app = NSRunningApplication(processIdentifier: pid), ignored[app.bundleIdentifier ?? ""] == nil else { return nil }
        return ManagedWindow.focused(in: app)?.frame
    }

    // 仅当尚未收到本次拖动对应的几何或焦点状态时返回假，交由下一次采样处理。
    private func finishDrop(_ session: inout Drag, at point: CGPoint) -> Bool {
        guard let info = windowInfo(session.number), info.pid == session.pid else { return true }
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == session.pid else { return false }
        guard ignored[app.bundleIdentifier ?? ""] == nil else { return true }
        session.gesture.update(at: point, windowFrame: info.frame, displays: WindowCoordinates.displays)
        let gesture = session.gesture
        guard gesture.moved else { return false }
        let tile = gesture.tile
        guard let area = gesture.display?.visibleArea, tile != nil || (restoreOnDrag && !originals.isEmpty) else { return true }
        guard let window = ManagedWindow.focused(in: app), let frame = window.frame, frame.matchesWindowFrame(info.frame) else { return false }
        if case .local(let local) = window, local.windowNumber != Int(session.number) { return true }
        if let tile {
            _ = apply(window.constrained(tile, within: [area]), to: window, current: frame, original: gesture.start)
        } else if let original = originals[window] {
            let fraction = (gesture.down.x - gesture.start.minX) / gesture.start.width
            let size = original.clamped(to: area).size
            let rect = CGRect(x: point.x - size.width * fraction, y: point.y - (gesture.down.y - gesture.start.minY),
                              width: size.width, height: size.height).clamped(to: area)
            if window.apply(window.constrained(rect, within: [area]), from: frame) { forget(window) }
        }
        return true
    }

    private func showPreview(_ tile: CGRect, command: WindowCommand) {
        previewReleaseTask?.cancel()
        previewReleaseTask = nil
        guard previewTarget?.tile != tile || previewTarget?.command != command else { return }
        previewTarget = (tile, command)
        // 将材质创建和绘制移出鼠标监听回调。若先松手或换边，排队的旧预览会自行失效。
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.previewTarget?.tile == tile, self.previewTarget?.command == command else { return }
                if self.preview == nil { self.preview = SnapPreviewPanel(command: command) }
                self.preview?.show(command, in: WindowCoordinates.flip(tile).insetBy(dx: 6, dy: 6))
            }
        }
    }

    private func hidePreview() {
        previewTarget = nil
        if preview?.isVisible == true { preview?.orderOut(nil) }
        guard preview != nil, previewReleaseTask == nil else { return }
        previewReleaseTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, self.drag == nil, self.previewTarget == nil, self.preview?.isVisible != true else { return }
            self.previewReleaseTask = nil
            self.preview?.contentView = nil
            self.preview?.close()
            self.preview = nil
            MemoryRelief.releaseUnusedHeap()
        }
    }
}

private final class SnapPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private let face: NSHostingView<SnapPreviewFace>

    init(command: WindowCommand) {
        face = NSHostingView(rootView: SnapPreviewFace(command: command))
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let surface = NSView()
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.alphaValue = 0.42
        glass.wantsLayer = true
        glass.layer?.cornerRadius = HandworkStyle.Radius.card
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        face.sizingOptions = []
        for view in [glass, face] as [NSView] {
            view.frame = surface.bounds
            view.autoresizingMask = [.width, .height]
            surface.addSubview(view)
        }
        contentView = surface
    }

    func show(_ command: WindowCommand, in target: CGRect) {
        if face.rootView.command != command { face.rootView = SnapPreviewFace(command: command) }
        let sameScreen = screen?.frame.contains(CGPoint(x: target.midX, y: target.midY)) == true
        let animate = isVisible && sameScreen && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? 0.14 : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(target, display: true)
        }
        if !isVisible { orderFrontRegardless() }
    }
}

private struct SnapPreviewFace: View {
    let command: WindowCommand
    @Environment(\.displayScale) private var scale

    private var title: String {
        switch command {
        case .left, .right, .top, .bottom: command.title + "半屏"
        default: command.title
        }
    }

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.card)
        shape.fill(LinearGradient(colors: [HandworkStyle.softAccent.opacity(0.28), HandworkStyle.accent.opacity(0.12)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { shape.strokeBorder(HandworkStyle.accent.opacity(0.82), lineWidth: 2) }
            .overlay {
                HStack(spacing: 6) {
                    Canvas { context, size in
                        let frame = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
                        context.stroke(Path(roundedRect: frame, cornerRadius: 2.5),
                                       with: .color(HandworkStyle.inkAccent.opacity(0.65)), lineWidth: 1)
                        let inside = frame.insetBy(dx: 1.5, dy: 1.5)
                        if let tile = command.destination(for: inside, screens: [inside], original: nil) {
                            context.fill(Path(roundedRect: tile, cornerRadius: 1), with: .color(HandworkStyle.inkAccent))
                        }
                    }.frame(width: 18, height: 14)
                    Text(verbatim: title).font(.system(size: 12, weight: .medium)).foregroundStyle(HandworkStyle.textPrimary)
                }
                .fixedSize().padding(.horizontal, 11).frame(height: 28)
                .background(HandworkStyle.surfaceElevated.opacity(0.94), in: Capsule())
                .overlay { Capsule().strokeBorder(HandworkStyle.accent.opacity(0.32), lineWidth: HandworkStyle.hairline(scale)) }
            }
            .allowsHitTesting(false)
    }
}

private final class WindowMouseMonitor {
    typealias Handler = @MainActor (CGEventType, CGPoint, Int64) -> Void

    private final class Receiver {
        let handle: Handler
        var tap: CFMachPort?

        init(_ handle: @escaping Handler) { self.handle = handle }
    }

    private let remove: @MainActor () -> Void

    private static let receive: CGEventTapCallBack = { _, type, event, context in
        if let context {
            let receiver = Unmanaged<Receiver>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    receiver.handle(type, .zero, 0)
                    if type == .tapDisabledByTimeout, let tap = receiver.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                } else {
                    receiver.handle(type, event.location, event.getIntegerValueField(.mouseEventClickState))
                }
            }
        }
        return Unmanaged.passUnretained(event)
    }

    @MainActor init(_ handle: @escaping Handler) {
        let receiver = Receiver(handle)
        let mask = [CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseUp].reduce(CGEventMask(0)) {
            $0 | (1 << $1.rawValue)
        }
        // 只读监听覆盖标题栏的嵌套跟踪循环，回调仅在主运行循环上执行。
        if CGPreflightListenEventAccess() || AXIsProcessTrusted(),
           let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                       eventsOfInterest: mask, callback: Self.receive, userInfo: Unmanaged.passUnretained(receiver).toOpaque()),
           let source = CFMachPortCreateRunLoopSource(nil, tap, 0) {
            receiver.tap = tap
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            remove = {
                withExtendedLifetime(receiver) {
                    CFRunLoopSourceInvalidate(source)
                    CFMachPortInvalidate(tap)
                }
            }
        } else {
            // 未获事件监听权限时沿用原有鼠标监视器，不请求新权限。
            let eventMask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
            let forward: (NSEvent) -> Void = { event in
                guard let type = CGEventType(rawValue: UInt32(event.type.rawValue)) else { return }
                let location = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
                let point = event.cgEvent?.location ?? WindowCoordinates.flip(CGRect(origin: location, size: .zero)).origin
                handle(type, point, Int64(event.clickCount))
            }
            let global = NSEvent.addGlobalMonitorForEvents(matching: eventMask, handler: forward)
            let local = NSEvent.addLocalMonitorForEvents(matching: eventMask) { event in forward(event); return event }
            remove = {
                if let global { NSEvent.removeMonitor(global) }
                if let local { NSEvent.removeMonitor(local) }
            }
        }
    }

    deinit {
        let remove = remove
        if Thread.isMainThread { MainActor.assumeIsolated { remove() } }
        else { DispatchQueue.main.async { remove() } }
    }
}
