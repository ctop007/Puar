import AppKit
import ApplicationServices
import Carbon

struct ClipScreen {
    let frame: CGRect
    let visible: CGRect
    let quartz: CGRect

    static var connected: [Self] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return Self(frame: screen.frame, visible: screen.visibleFrame, quartz: CGDisplayBounds(id.uint32Value))
        }
    }

    func appKitRect(_ rect: CGRect) -> CGRect {
        // 两个接口均使用桌面逻辑坐标，与帧缓冲区的像素数无关。
        let sx = frame.width / quartz.width
        let sy = frame.height / quartz.height
        return CGRect(x: frame.minX + (rect.minX - quartz.minX) * sx,
                      y: frame.maxY - (rect.maxY - quartz.minY) * sy,
                      width: rect.width * sx, height: rect.height * sy)
    }

    func quartzPoint(_ point: CGPoint) -> CGPoint {
        let sx = quartz.width / frame.width
        let sy = quartz.height / frame.height
        return CGPoint(x: quartz.minX + (point.x - frame.minX) * sx,
                       y: quartz.minY + (frame.maxY - point.y) * sy)
    }

    static func quartzPoint(for point: CGPoint, screens: [ClipScreen] = connected) -> CGPoint? {
        guard let screen = screens.first(where: { $0.frame.contains(point) }) ?? screens.min(by: {
            hypot(max($0.frame.minX - point.x, 0, point.x - $0.frame.maxX),
                  max($0.frame.minY - point.y, 0, point.y - $0.frame.maxY)) <
            hypot(max($1.frame.minX - point.x, 0, point.x - $1.frame.maxX),
                  max($1.frame.minY - point.y, 0, point.y - $1.frame.maxY))
        }) else { return nil }
        return screen.quartzPoint(point)
    }
}

struct ClipAnchor {
    let rect: CGRect
    let screen: ClipScreen
    let atCaret: Bool

    static func resolve(caret: CGRect?, selectionLength: Int?, pointer: CGPoint, screens: [ClipScreen]) -> Self? {
        if selectionLength == 0, let caret, caret.origin.x.isFinite, caret.origin.y.isFinite,
           (2...180).contains(caret.size.height), (0...12).contains(caret.size.width),
           let screen = screens.first(where: { $0.quartz.contains(CGPoint(x: caret.midX, y: caret.midY)) }) {
            let rect = screen.appKitRect(caret)
            if screen.visible.contains(CGPoint(x: rect.midX, y: rect.midY)) {
                return Self(rect: rect, screen: screen, atCaret: true)
            }
        }
        guard let screen = screens.first(where: { $0.frame.contains(pointer) }) ?? screens.min(by: {
            distance(pointer, to: $0.frame) < distance(pointer, to: $1.frame)
        }) else { return nil }
        return Self(rect: CGRect(origin: pointer, size: .zero), screen: screen, atCaret: false)
    }

    private static func distance(_ p: CGPoint, to r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }

    func panelFrame(height: CGFloat, width preferredWidth: CGFloat = ClipPref.defaultCaretWidth) -> CGRect {
        let bounds = screen.visible.insetBy(dx: 4, dy: 4)
        let clampedWidth = min(max(preferredWidth, ClipPref.minCaretWidth), ClipPref.maxCaretWidth)
        let width = min(clampedWidth, bounds.width)
        let preferredX: CGFloat
        if atCaret {
            preferredX = rect.minX - 12
        } else if rect.minX + 20 + width <= bounds.maxX {
            preferredX = rect.minX + 20
        } else {
            preferredX = rect.minX - 12 - width
        }
        let x = min(max(preferredX, bounds.minX), bounds.maxX - width)
        let gap: CGFloat = atCaret ? 5 : 9
        // 可见区域较窄时，面板在水平方向上可能与鼠标箭头重叠。
        // 在指针热点下方为向下延伸的箭杆留出空间。
        let spansPointer = !atCaret && x < rect.minX + 20 && x + width > rect.minX
        let belowGap: CGFloat = spansPointer ? 24 : gap
        let below = max(0, rect.minY - belowGap - bounds.minY)
        let above = max(0, bounds.maxY - rect.maxY - gap)
        let opensBelow = below >= height || below >= above
        let h: CGFloat
        if !atCaret && !spansPointer && height > max(below, above) {
            // 指针位于屏幕中部且面板在其侧边时，允许利用完整屏幕高度，避免列表被压成小方框。
            h = max(1, min(height, bounds.height))
        } else {
            h = max(1, min(height, opensBelow ? below : above, bounds.height))
        }
        let y = opensBelow ? rect.minY - belowGap - h : rect.maxY + gap
        return CGRect(x: x, y: min(max(y, bounds.minY), bounds.maxY - h), width: width, height: h)
    }
}

enum ClipAX {
    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func focus(pid: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let value = attribute(app, kAXFocusedUIElementAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.08)
        return element
    }

    static func element(at quartzPoint: CGPoint, pid: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(quartzPoint.x), Float(quartzPoint.y), &hit) == .success,
              let hit else { return nil }
        AXUIElementSetMessagingTimeout(hit, 0.08)
        return hit
    }

    static func parent(of element: AXUIElement) -> AXUIElement? {
        guard let value = attribute(element, kAXParentAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let parent = value as! AXUIElement
        AXUIElementSetMessagingTimeout(parent, 0.08)
        return parent
    }

    /// 通过 WebKit / Electron 文本标记接口读取非编辑区选中的文字。
    static func textFromMarkerRange(_ element: AXUIElement) -> (text: String, bounds: CGRect?)? {
        guard let markerRange = attribute(element, "AXSelectedTextMarkerRange") else { return nil }
        var rawText: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            "AXStringForTextMarkerRange" as CFString,
            markerRange,
            &rawText
        ) == .success, let text = rawText as? String, !text.isEmpty else {
            return nil
        }
        var bounds: CGRect?
        var rawBounds: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(
            element,
            "AXBoundsForTextMarkerRange" as CFString,
            markerRange,
            &rawBounds
        ) == .success, let rawBounds, CFGetTypeID(rawBounds) == AXValueGetTypeID() {
            var rect = CGRect.zero
            if AXValueGetValue(rawBounds as! AXValue, .cgRect, &rect) {
                bounds = rect
            }
        }
        return (text, bounds)
    }

    static func secure(_ element: AXUIElement) -> Bool {
        (attribute(element, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
    }

    static func selection(_ element: AXUIElement) -> CFRange? {
        guard !secure(element), let value = attribute(element, kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
        return range
    }

    static func editable(_ element: AXUIElement) -> Bool {
        if let explicit = attribute(element, "AXEditable") as? Bool { return explicit }
        let role = attribute(element, kAXRoleAttribute) as? String
        guard [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) else { return false }
        var writable = DarwinBoolean(false)
        // 网页编辑器有时只允许替换选中的文字，没有可写的完整 AXValue。
        return [kAXValueAttribute, kAXSelectedTextAttribute].contains { attribute in
            AXUIElementIsAttributeSettable(element, attribute as CFString, &writable) == .success && writable.boolValue
        }
    }

    static func caret(_ element: AXUIElement, range: CFRange) -> CGRect? {
        guard range.length == 0 else { return nil }
        guard let zero = bounds(element, range: range) else { return nil }
        guard zero.width == 0, zero.height > 0 else { return zero }
        // 部分 NSTextView 返回的零宽矩形比实际绘制的插入点高一行。
        // 只比较横向边缘与插入点相接的辅助功能字符矩形。
        // 换行符、无法查询的范围和其他显示行上的字符均不能作为校正依据。
        let indices = [range.location, range.location - 1].filter { $0 >= 0 }
        var correction: CGRect?
        for index in indices {
            guard let glyph = bounds(element, range: CFRange(location: index, length: 1)),
                  let rect = corroboratedCaret(zero, glyph: glyph) else { continue }
            if rect == zero { return zero }
            if let insertionLine = lineNumber(element, at: range.location), let glyphLine = lineNumber(element, at: index),
               insertionLine != glyphLine { continue }
            correction = rect
        }
        return correction ?? zero
    }

    static func corroboratedCaret(_ zero: CGRect, glyph: CGRect) -> CGRect? {
        guard zero.width == 0, zero.height >= 2, glyph.width > 0, abs(zero.height - glyph.height) <= 1.5,
              min(abs(zero.minX - glyph.minX), abs(zero.minX - glyph.maxX)) <= 1.5 else { return nil }
        if abs(zero.minY - glyph.minY) <= 1.5 { return zero }
        guard abs(zero.maxY - glyph.minY) <= 1.5 else { return nil }
        return CGRect(x: zero.minX, y: glyph.minY, width: 0, height: glyph.height)
    }

    private static func lineNumber(_ element: AXUIElement, at index: CFIndex) -> Int? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXLineForIndexParameterizedAttribute as CFString,
                NSNumber(value: index), &result) == .success else { return nil }
        return (result as? NSNumber)?.intValue
    }

    static func bounds(_ element: AXUIElement, range: CFRange) -> CGRect? {
        var range = range
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &result) == .success,
              let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        return AXValueGetValue(result as! AXValue, .cgRect, &rect) ? rect : nil
    }
}

struct ClipInvocation {
    let app: NSRunningApplication?
    let element: AXUIElement?
    let range: CFRange?
    let anchor: ClipAnchor
    let canTargetPaste: Bool

    private static var canSendPaste: Bool {
        AXIsProcessTrusted() && CGPreflightPostEventAccess() && !IsSecureEventInputEnabled()
    }

    static func capture() -> Self? {
        let app = NSWorkspace.shared.frontmostApplication
        let pointer = NSEvent.mouseLocation
        return capture(app: app, pointer: pointer, screens: ClipScreen.connected)
    }

    static func capture(app: NSRunningApplication?, pointer: CGPoint, screens: [ClipScreen]) -> Self? {
        let element = app.flatMap { ClipAX.focus(pid: $0.processIdentifier) }
        let range = element.flatMap(ClipAX.selection)
        let editable = element.map { !ClipAX.secure($0) && ClipAX.editable($0) } == true
        let rect = editable ? element.flatMap { el in range.flatMap { ClipAX.caret(el, range: $0) } } : nil
        guard let anchor = ClipAnchor.resolve(caret: rect, selectionLength: range?.length, pointer: pointer, screens: screens) else { return nil }
        return Self(app: app, element: element, range: range, anchor: anchor, canTargetPaste: editable && canSendPaste)
    }

    func validPasteTarget() -> Bool {
        guard canTargetPaste, Self.canSendPaste, let app, !app.isTerminated, app.isActive, let element,
              let now = ClipAX.focus(pid: app.processIdentifier), CFEqual(element, now),
              !ClipAX.secure(now), ClipAX.editable(now) else { return false }
        // 部分输入框只暴露编辑能力，不提供光标范围。已知范围时仍必须精确匹配。
        guard let range else { return true }
        guard let current = ClipAX.selection(now) else { return false }
        return current.location == range.location && current.length == range.length
    }
}
