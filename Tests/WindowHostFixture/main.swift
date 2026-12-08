import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: CGRect(x: 150, y: 220, width: 500, height: 360),
                      styleMask: [.titled, .resizable, .miniaturizable, .closable], backing: .buffered, defer: false)
window.title = "Puar 窗口排列验收"
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
app.run()
