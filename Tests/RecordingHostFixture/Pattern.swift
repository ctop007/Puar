import AppKit

/// Opaque generated content only. Never takes focus, handles input, or emits audio.
@main @MainActor
final class Pattern: NSObject, NSApplicationDelegate {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1])
    var window: NSWindow!
    var timer: Timer?
    let start = ProcessInfo.processInfo.systemUptime
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = Pattern()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let clickTarget = CommandLine.arguments.contains("--click-target")
        let display = NSScreen.main?.visibleFrame ?? .zero
        let frame = clickTarget ? NSRect(x: floor(display.midX - 128), y: floor(display.midY), width: 256, height: 144)
                                : NSRect(x: 12, y: 52, width: 256, height: 144)
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = true
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = !clickTarget
        if clickTarget {
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        }
        window.title = "Puar · 合成录制验收"
        window.contentView = PatternView(frame: NSRect(origin: .zero, size: frame.size))
        window.orderFrontRegardless()
        let state: [String: Any] = ["pid": getpid(), "window": window.windowNumber]
        try? JSONSerialization.data(withJSONObject: state).write(to: directory.appendingPathComponent("window.json"), options: .atomic)
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if ProcessInfo.processInfo.systemUptime - self.start > 2100 || FileManager.default.fileExists(atPath: self.directory.appendingPathComponent("exit").path) {
                    NSApp.terminate(nil); return
                }
                (self.window.contentView as? PatternView)?.needsDisplay = true
                self.window.displayIfNeeded()
            }
        }
    }
}

final class PatternView: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let tick = Int(ProcessInfo.processInfo.systemUptime * 30)
        NSColor(calibratedRed: 0.12, green: 0.23, blue: 0.38, alpha: 1).setFill()
        bounds.fill()
        NSColor(calibratedRed: 0.24, green: 0.81, blue: 0.64, alpha: 1).setFill()
        CGRect(x: tick % 220, y: 22, width: 30, height: 72).fill()
        let text = "Puar  " + String(tick % 100_000)
        (text as NSString).draw(at: CGPoint(x: 12, y: 101), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 18, weight: .medium), .foregroundColor: NSColor.white
        ])
    }
}
