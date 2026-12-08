import AppKit

/// Synthetic external application. Its paste action reads ONLY the fixture's private board.
final class FixtureText: NSTextView {
    var fixtureBoard: NSPasteboard!
    var pasteActions = 0
    override func paste(_ sender: Any?) {
        pasteActions += 1
        if let value = fixtureBoard.string(forType: .string) { insertText(value, replacementRange: selectedRange()) }
    }
}

@main @MainActor
final class FixtureEditor: NSObject, NSApplicationDelegate {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    var window: NSWindow!
    var input: FixtureText!
    var timer: Timer?
    var cmdVEvents = 0
    var ctrlOptVEvents = 0
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = FixtureEditor()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { !$0.frame.contains(pointer) } ?? NSScreen.main!
        let area = screen.visibleFrame
        let edge = FileManager.default.fileExists(atPath: folder.appendingPathComponent("edge").path)
        let size = edge ? NSSize(width: 220, height: 74) : NSSize(width: 400, height: 200)
        let x = edge ? area.maxX - size.width - 8 : (pointer.x < area.midX ? area.maxX - 430 : area.minX + 30)
        let y = edge ? area.minY + 8 : (pointer.y < area.midY ? area.maxY - 260 : area.minY + 40)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                          backing: .buffered, defer: false, screen: screen)
        let origin = NSPoint(x: x, y: y)
        window.setFrameOrigin(origin)
        window.title = "Puar 验收 · 合成草稿"
        input = FixtureText(usingTextLayoutManager: false)
        input.frame = window.contentView!.bounds
        input.fixtureBoard = NSPasteboard(name: .init(CommandLine.arguments[2]))
        input.isEditable = true
        input.font = .systemFont(ofSize: 16)
        input.string = "会议链接："
        input.setSelectedRange(NSRange(location: input.string.utf16.count, length: 0))
        window.contentView = input
        let bar = NSMenu()
        let appMenu = NSMenuItem()
        appMenu.submenu = NSMenu(title: "合成编辑器")
        bar.addItem(appMenu)
        let edit = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let contents = NSMenu(title: "编辑")
        // This editor consumes a named pasteboard. AppKit's generic menu
        // validation checks the public board, which this fixture must not read.
        contents.autoenablesItems = false
        contents.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v").target = input
        edit.submenu = contents
        bar.addItem(edit)
        NSApp.mainMenu = bar
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 9 {
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if flags.contains(.command) { self?.cmdVEvents += 1 }
                if flags.contains([.control,.option]) { self?.ctrlOptVEvents += 1 }
            }
            return event
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window.makeFirstResponder(input)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.window.setFrameOrigin(origin) }
        let deadline = Date().addingTimeInterval(180)
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.report(deadline: deadline) }
        }
    }

    private func report(deadline: Date) {
        if Date() > deadline || FileManager.default.fileExists(atPath: folder.appendingPathComponent("exit").path) {
            NSApp.terminate(nil)
            return
        }
        let request = folder.appendingPathComponent("focus-editor")
        if FileManager.default.fileExists(atPath: request.path) {
            try? FileManager.default.removeItem(at: request)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(input)
        }
        if input.isEditable, FileManager.default.fileExists(atPath: folder.appendingPathComponent("readonly").path) {
            input.isEditable = false
            input.isSelectable = true
            input.setSelectedRange(NSRange(location: 0, length: 2))
            window.makeFirstResponder(input)
        }
        let bounds = input.firstRect(forCharacterRange: input.selectedRange(), actualRange: nil)
        var line = CGRect.zero
        if let layout = input.layoutManager, layout.numberOfGlyphs > 0 {
            let used = layout.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil)
            let origin = input.textContainerOrigin
            line = window.convertToScreen(input.convert(used.offsetBy(dx: origin.x, dy: origin.y), to: nil))
        }
        let state: [String: Any] = ["textLine": NSStringFromRect(line), "editable": input.isEditable, "window": NSStringFromRect(window.frame), "screen": NSStringFromRect(window.screen?.frame ?? .zero), "appActive": NSApp.isActive, "key": window.isKeyWindow, "firstResponder": window.firstResponder === input,
            "cmdVEvents":cmdVEvents, "ctrlOptVEvents":ctrlOptVEvents, "pasteActions":input.pasteActions,
            "caret": [bounds.minX,bounds.minY,bounds.width,bounds.height], "text": input.string, "pid": ProcessInfo.processInfo.processIdentifier]
        if let json = try? JSONSerialization.data(withJSONObject: state) {
            try? json.write(to: folder.appendingPathComponent("state.json"), options: .atomic)
        }
    }
}
