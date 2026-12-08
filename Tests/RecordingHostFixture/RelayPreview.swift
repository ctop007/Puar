import AppKit

/// Uses the production proxy window with a local fixture store. No keychain or network writes.
@main
@MainActor
final class RelayPreviewFixture: NSObject, NSApplicationDelegate {
    private var proxy: ProxyController?
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = RelayPreviewFixture()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.count == 3, let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] else {
            NSApp.terminate(nil); return
        }
        let folder = URL(fileURLWithPath: home).standardizedFileURL
        let file = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        let store = URL(fileURLWithPath: CommandLine.arguments[2]).standardizedFileURL
        guard file.deletingLastPathComponent().path == folder.path, store.deletingLastPathComponent().path == folder.path,
              RelayFiles.root.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/") else {
            NSApp.terminate(nil); return
        }
        let model = ProxyController(defaults: UserDefaults(suiteName: "fixture.relay")!,
                                    sessionsRoot: folder.appendingPathComponent("sessions")) { value in
            try JSONEncoder().encode(value).write(to: store, options: .atomic)
        }
        proxy = model
        model.page = "订阅"
        model.show()
        model.fetch(file: file)
    }
}
