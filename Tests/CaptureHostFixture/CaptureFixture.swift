import AppKit

@MainActor
private final class FixtureDelegate: NSObject, NSApplicationDelegate {
    let workspace: URL
    let pins = PinCollection()
    let capture = CaptureController()
    var editor: CapturePanel?
    var filename = ""
    var timer: Timer?
    weak var prepared: NSSavePanel?

    init(workspace: URL) { self.workspace = workspace }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let size = CGSize(width: 320, height: 160)
        guard let context = CGContext(data: nil, width: 640, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let screen = NSScreen.screens.last else { NSApp.terminate(nil); return }
        context.setFillColor(CGColor(red: 0.07, green: 0.31, blue: 0.53, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 320))
        guard let image = context.makeImage() else { NSApp.terminate(nil); return }
        let frame = CGRect(origin: CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY), size: size)
        let snapshot = RegionSnapshot(image: image, frame: frame)
        pins.add(snapshot)
        pins.add(RegionSnapshot(image: image, frame: frame.offsetBy(dx: 50, dy: 60)))
        pins.show()
        let owner = capture.showSelector(on: screen, frame: frame, image: image, direct: false)
        owner.title = "截图标注"
        editor = owner
        guard let selector = owner.contentView as? RegionSelector else { return }
        for (type, point) in [(NSEvent.EventType.leftMouseDown, CGPoint.zero), (.leftMouseUp, CGPoint(x: size.width, y: size.height))] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: owner.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else { return }
            if type == .leftMouseDown { selector.mouseDown(with: event) } else { selector.mouseUp(with: event) }
        }
        let bar = selector.subviews.first { $0.accessibilityRole() == .toolbar }
        bar?.subviews.compactMap { $0 as? NSButton }.first { $0.title == "标注" }?.performClick(nil)
        guard let canvas = selector.canvas else { return }
        let center = CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)
        for (type, point) in [(NSEvent.EventType.leftMouseDown, center), (.leftMouseDragged, CGPoint(x: center.x + 70, y: center.y + 38)),
                              (.leftMouseUp, CGPoint(x: center.x + 70, y: center.y + 38))] {
            guard let event = NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: owner.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1) else { return }
            if type == .leftMouseDown { canvas.mouseDown(with: event) }
            else if type == .leftMouseDragged { canvas.mouseDragged(with: event) } else { canvas.mouseUp(with: event) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.report() }
        }
    }

    private func report() {
        guard let editor else { return }
        if let panel = editor.attachedSheet as? NSSavePanel, panel !== prepared {
            panel.directoryURL = workspace
            filename = panel.nameFieldStringValue
            prepared = panel
        }
        let sheetReady = prepared?.isVisible == true && editor.attachedSheet === prepared &&
            prepared?.directoryURL?.resolvingSymlinksInPath() == workspace.resolvingSymlinksInPath() &&
            !filename.isEmpty && prepared?.nameFieldStringValue == filename
        let state: [String: Any] = ["edited":(editor.contentView as? RegionSelector)?.canvas?.marks.isEmpty == false, "sheetReady":sheetReady,
            "editorVisible":editor.isVisible, "pinCount":pins.pins.count,
            "visiblePins":pins.pins.filter { $0.window.isVisible }.count, "pid":getpid()]
        try? JSONSerialization.data(withJSONObject: state).write(to: workspace.appendingPathComponent("state.json"), options: .atomic)
    }
}

@main
private struct CaptureFixture {
    @MainActor static func main() {
        guard CommandLine.arguments.count > 1 else { return }
        let workspace = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = FixtureDelegate(workspace: workspace)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
