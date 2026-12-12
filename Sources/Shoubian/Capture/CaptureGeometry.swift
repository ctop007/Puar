import AppKit
import ScreenCaptureKit

enum CaptureGeometry {
    static func box(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x-b.x), height: abs(a.y-b.y))
    }

    /// 原生视图的纵坐标向上递增，CGImage 的像素行从顶部开始。
    static func pixelRect(_ local: CGRect, displaySize: CGSize, imageSize: CGSize) -> CGRect {
        guard displaySize.width > 0, displaySize.height > 0 else { return .zero }
        let sx = imageSize.width / displaySize.width, sy = imageSize.height / displaySize.height
        return CGRect(x: local.minX * sx, y: (displaySize.height - local.maxY) * sy,
                      width: local.width * sx, height: local.height * sy)
            .integral.intersection(CGRect(origin: .zero, size: imageSize))
    }

    static func inside(_ r: CGRect, _ bounds: CGRect) -> CGRect {
        let w = min(r.width, bounds.width), h = min(r.height, bounds.height)
        return CGRect(x: max(bounds.minX, min(r.minX, bounds.maxX - w)),
                      y: max(bounds.minY, min(r.minY, bounds.maxY - h)), width: w, height: h)
    }

    /// 以截图像素为单位，在 Retina 屏幕和缩放后的贴图画布上保持相同的微调精度。
    static func arrowDelta(_ event: NSEvent, pixel: CGSize) -> CGPoint? {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return nil }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 123: return CGPoint(x: -pixel.width * step, y: 0)
        case 124: return CGPoint(x: pixel.width * step, y: 0)
        case 125: return CGPoint(x: 0, y: -pixel.height * step)
        case 126: return CGPoint(x: 0, y: pixel.height * step)
        default: return nil
        }
    }
}

extension NSScreen {
    var captureDisplayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

struct RegionSnapshot {
    let image: CGImage
    let frame: CGRect
}

enum CaptureWindowFrames {
    // 此列表按屏幕从前到后排列。在打开截屏面板之前取一次，与冻结的画面一起使用。
    static func visible() -> [CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let rows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let level = row[kCGWindowLayer as String] as? Int,
                  (Int(CGWindowLevelForKey(.normalWindow))...Int(CGWindowLevelForKey(.modalPanelWindow))).contains(level),
                  let alpha = row[kCGWindowAlpha as String] as? Double, alpha > 0,
                  let value = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: value), frame.width >= 4, frame.height >= 4
            else { return nil }
            return frame
        }
    }

    static func local(_ frames: [CGRect], on display: CGRect) -> [CGRect] {
        frames.compactMap { frame in
            let rect = frame.intersection(display)
            guard rect.width >= 4, rect.height >= 4 else { return nil }
            return CGRect(x: rect.minX - display.minX, y: display.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
    }
}

enum ScreenSnapshot {
    static func take(_ id: CGDirectDisplayID) async throws -> CGImage {
        // 在选区面板出现前读取显示器合成后的像素，保留 WindowServer 绘制的窗口边框和投影。
        if #available(macOS 26, *), let mode = CGDisplayCopyDisplayMode(id) {
            let settings = SCScreenshotConfiguration()
            settings.width = mode.pixelWidth
            settings.height = mode.pixelHeight
            settings.showsCursor = false
            settings.ignoreShadows = false
            settings.ignoreClipping = false
            settings.dynamicRange = .sdr
            settings.displayIntent = .local
            let result = try await SCScreenshotManager.captureScreenshot(rect: CGDisplayBounds(id), configuration: settings)
            guard let image = result.sdrImage else { throw CocoaError(.fileReadUnknown) }
            return image
        }
        if #available(macOS 15.2, *) {
            return try await SCScreenshotManager.captureImage(in: CGDisplayBounds(id))
        }
        return try await captureWithSystemTool(on: id)
    }

    /// 15.0–15.1 只有按窗口过滤的框架接口，系统截屏工具用从主屏起算的显示器序号。
    static func captureWithSystemTool(on id: CGDirectDisplayID) async throws -> CGImage {
        guard let index = await MainActor.run(body: { NSScreen.screens.firstIndex { $0.captureDisplayID == id } })
        else { throw CocoaError(.fileNoSuchFile) }
        return try await Task.detached(priority: .userInitiated) {
            let files = FileManager.default
            let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: directory) }
            let output = directory.appendingPathComponent("screen.png")
            let command = Process()
            command.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            command.arguments = ["-x", "-D", String(index + 1), output.path]
            try command.run()
            command.waitUntilExit()
            guard command.terminationStatus == 0,
                  let source = CGImageSourceCreateWithURL(output as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { throw CocoaError(.fileReadUnknown) }
            return image
        }.value
    }
}

@MainActor
class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var escape: (() -> Void)?
    var onContentClick: ((CGPoint) -> Void)?
    private var pressed: CGPoint?
    override func sendEvent(_ event: NSEvent) {
        if let onContentClick {
            switch event.type {
            case .leftMouseDown:
                let hit = contentView?.hitTest(event.locationInWindow)
                // 滚动条使用系统原生的拖动行为，操作滚动条时保留译文。
                if !(hit is NSScroller) { pressed = event.locationInWindow; return }
            case .leftMouseDragged where pressed != nil:
                return
            case .leftMouseUp:
                if let down = pressed {
                    pressed = nil
                    let up = event.locationInWindow
                    if hypot(up.x-down.x, up.y-down.y) < 5, contentView?.bounds.contains(up) == true { onContentClick(up) }
                    return
                }
            default: break
            }
        }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) { escape?() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53, let text = firstResponder as? NSTextView, text.hasMarkedText() { return false }
        if event.keyCode == 53 { if !event.isARepeat { escape?() }; return true }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if !event.isARepeat { escape?() }
        } else { super.keyDown(with: event) }
    }

    static func overlay(frame: CGRect, content: NSView, orderFront: Bool = true, escape: @escaping () -> Void) -> CapturePanel {
        let window = CapturePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.contentView = content
        window.escape = escape
        window.animationBehavior = .none
        window.setFrame(frame, display: false)
        content.layoutSubtreeIfNeeded()
        window.display()
        if orderFront { window.makeKeyAndOrderFront(nil) }
        return window
    }
}
