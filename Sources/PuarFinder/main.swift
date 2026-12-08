import AppKit
import FinderSync
import FinderMenuKit

@objc(PuarFinderSync)
final class PuarFinderSync: FIFinderSync {
    private var actions = [Int: FinderMenuAction]()
    private var nextTag = 1
    private var selection: FinderSelection?

    override init() {
        super.init()
        updateVolumes()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(self, selector: #selector(updateVolumes), name: name, object: nil)
        }
    }

    deinit { NSWorkspace.shared.notificationCenter.removeObserver(self) }

    @objc private func updateVolumes() {
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
        FIFinderSyncController.default().directoryURLs = Set(volumes + [URL(fileURLWithPath: "/", isDirectory: true)])
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard [.contextualMenuForItems, .contextualMenuForContainer, .contextualMenuForSidebar].contains(menuKind) else { return nil }
        let finder = FIFinderSyncController.default()
        let container = menuKind == .contextualMenuForContainer
        let items = menuKind == .contextualMenuForItems ? finder.selectedItemURLs() ?? [] : []
        let selection = FinderSelection(items: items, target: finder.targetedURL(), isContainer: container)
        guard let selection else { return nil }
        var menu: NSMenu?
        onMain {
            self.selection = selection
            self.actions.removeAll(keepingCapacity: true)
            do {
                let prefs = try FinderStore.shared().preferences()
                menu = FinderMenu.make(for: selection, preferences: prefs) { title, action in
                    let item = NSMenuItem(title: title, action: #selector(self.performMenuAction(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = self.nextTag
                    self.actions[item.tag] = action
                    self.nextTag += 1
                    return item
                }
            } catch {
                let fallback = NSMenu()
                fallback.addItem(withTitle: "右键助手设置…", action: #selector(self.showSettings), keyEquivalent: "").target = self
                menu = fallback
            }
        }
        return menu
    }

    // 访达可以在 XPC 工作队列请求菜单。选区在回调中快照，AppKit 菜单和对应操作统一在主线程处理。
    private func onMain(_ work: @MainActor () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated { work() } }
        else { DispatchQueue.main.sync { work() } }
    }

    private var hostURL: URL {
        Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    @objc private func showSettings() {
        openHost(URL(string: "puar-finder://settings")!) { _ in }
    }

    @objc private func performMenuAction(_ sender: NSMenuItem) {
        onMain { self.perform(sender.tag) }
    }

    @MainActor private func perform(_ tag: Int) {
        guard let action = actions[tag], let selection else { return }
        do {
            switch action {
            case .copyPaths, .copyNames:
                let board = NSPasteboard.general
                board.clearContents()
                guard board.setString(selection.copiedText(paths: action == .copyPaths), forType: .string) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            case .perform(let command):
                let store = try FinderStore.shared()
                let link = try store.enqueue(FinderRequest(command: command, selection: selection))
                openHost(link) { error in
                    if error != nil, let id = FinderStore.requestID(link) { store.discard(id) }
                }
            }
        } catch { Self.report(error) }
    }

    private func openHost(_ link: URL, completion: @escaping (Error?) -> Void) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.open([link], withApplicationAt: hostURL, configuration: config) { _, error in
            completion(error)
            if let error { DispatchQueue.main.async { Self.report(error) } }
        }
    }

    private static func report(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "右键操作未完成"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
