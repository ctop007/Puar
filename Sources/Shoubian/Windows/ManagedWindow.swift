import AppKit
import ApplicationServices

@MainActor
enum WindowCoordinates {
    // 全局坐标以菜单栏主屏为基准，与当前获得焦点的屏幕无关。
    static func flip(_ rect: CGRect) -> CGRect {
        flip(rect, primaryTop: NSScreen.screens.first?.frame.maxY ?? 0)
    }

    private static func flip(_ rect: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }

    static var visibleAreas: [CGRect] {
        displays.map(\.visibleArea).sorted {
            $0.minX == $1.minX ? $0.minY < $1.minY : $0.minX < $1.minX
        }
    }

    static var displays: [WindowDisplay] {
        let screens = NSScreen.screens
        guard let top = screens.first?.frame.maxY else { return [] }
        return screens.map { WindowDisplay(bounds: flip($0.frame, primaryTop: top), visibleArea: flip($0.visibleFrame, primaryTop: top)) }
    }
}

private extension AXUIElement {
    func value(_ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &result) == .success else { return nil }
        return result
    }

    var windowFrame: CGRect? {
        let keys = [kAXPositionAttribute, kAXSizeAttribute]
        var result: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(self, keys as CFArray, [], &result)
        let values: [AnyObject]
        if status == .notImplemented || status == .attributeUnsupported {
            guard let position = value(kAXPositionAttribute), let size = value(kAXSizeAttribute) else { return nil }
            values = [position, size]
        } else {
            guard status == .success, let pair = result as? [AnyObject], pair.count == 2 else { return nil }
            values = pair
        }
        var point = CGPoint.zero, size = CGSize.zero
        guard values.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }),
              AXValueGetValue(values[0] as! AXValue, .cgPoint, &point),
              AXValueGetValue(values[1] as! AXValue, .cgSize, &size),
              point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }

    func writable(_ name: String) -> Bool {
        var result = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(self, name as CFString, &result) == .success && result.boolValue
    }
}

@MainActor
enum ManagedWindow: Hashable {
    case external(AXUIElement)
    case local(NSWindow)

    static func focused(in app: NSRunningApplication) -> Self? {
        if app == .current {
            guard let window = NSApp.keyWindow ?? NSApp.mainWindow,
                  window.isVisible, window.styleMask.contains(.titled), !(window is NSPanel),
                  !window.styleMask.contains(.fullScreen), !window.isMiniaturized else { return nil }
            return .local(window)
        }
        guard AXIsProcessTrusted(), !app.isTerminated else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.2)
        guard let raw = element.value(kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let window = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 0.2)
        guard window.value("AXFullScreen") as? Bool != true,
              window.value(kAXMinimizedAttribute) as? Bool != true,
              window.writable(kAXPositionAttribute) else { return nil }
        return .external(window)
    }

    var frame: CGRect? {
        switch self {
        case .local(let window): return WindowCoordinates.flip(window.frame)
        case .external(let window): return window.windowFrame
        }
    }

    func apply(_ target: CGRect, from current: CGRect) -> Bool {
        switch self {
        case .local(let window):
            guard target.size == current.size || window.styleMask.contains(.resizable) else { return false }
            window.setFrame(WindowCoordinates.flip(target), display: true)
            return WindowCoordinates.flip(window.frame).matchesWindowFrame(target)
        case .external(let window):
            let resize = current.size != target.size
            if resize && !window.writable(kAXSizeAttribute) { return false }
            var origin = target.origin, size = target.size
            guard let position = AXValueCreate(.cgPoint, &origin),
                  let dimensions = AXValueCreate(.cgSize, &size) else { return false }
            // 增强辅助功能会分别动画化位置和尺寸，写入期间暂时关闭，避免两段动画相互覆盖。
            var pid: pid_t = 0
            guard AXUIElementGetPid(window, &pid) == .success else { return false }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.2)
            let enhanced = "AXEnhancedUserInterface" as CFString
            let suspendAnimations = app.value(enhanced as String) as? Bool == true &&
                AXUIElementSetAttributeValue(app, enhanced, kCFBooleanFalse) == .success
            defer {
                if suspendAnimations { _ = AXUIElementSetAttributeValue(app, enhanced, kCFBooleanTrue) }
            }
            return Self.applyFrame(target, from: current, read: { window.windowFrame }, move: {
                _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
            }, resize: {
                _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
            })
        }
    }

    static func applyFrame(_ target: CGRect, from current: CGRect, read: () -> CGRect?,
                           move: () -> Void, resize: () -> Void) -> Bool {
        var actual = current
        for _ in 0..<2 {
            if actual.origin != target.origin { move() }
            if actual.size != target.size { resize() }
            guard let measured = read() else { return false }
            actual = measured
            if actual.matchesWindowFrame(target) { return true }
            // 目标应用可能在调整尺寸时推回原点。按实测位置再对齐一次。
            if actual.origin != target.origin {
                move()
                guard let aligned = read() else { return false }
                actual = aligned
                if actual.matchesWindowFrame(target) { return true }
            }
        }
        return false
    }
}

extension CGRect {
    func matchesWindowFrame(_ other: CGRect) -> Bool {
        abs(minX - other.minX) <= 1 && abs(minY - other.minY) <= 1 &&
            abs(maxX - other.maxX) <= 1 && abs(maxY - other.maxY) <= 1 &&
            abs(width - other.width) <= 1 && abs(height - other.height) <= 1
    }
}
