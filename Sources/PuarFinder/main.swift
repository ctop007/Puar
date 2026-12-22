import AppKit
import Darwin
import FinderSync
import FinderMenuKit

@objc(PuarFinderSync)
final class PuarFinderSync: FIFinderSync {
    private static let lifecycleLock = NSLock()
    private static var activeInstances = 0

    private struct BoundMenuAction {
        let action: FinderMenuAction
        let selection: FinderSelection
    }

    private var actions = [Int: BoundMenuAction]()
    private var actionOrder = [Int]()
    private var nextTag = 1
    private static let maxRetainedActions = 48

    override init() {
        super.init()
        Self.lifecycleLock.lock()
        Self.activeInstances += 1
        Self.lifecycleLock.unlock()
        updateVolumes()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(self, selector: #selector(updateVolumes), name: name, object: nil)
        }
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        Self.lifecycleLock.lock()
        Self.activeInstances -= 1
        let remaining = Self.activeInstances
        Self.lifecycleLock.unlock()
        // 文件面板等临时宿主销毁扩展实例后，进程常会卡在主事件循环成为僵尸进程；延迟复核无活跃实例时主动退出。
        if remaining == 0, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                Self.lifecycleLock.lock()
                let stillEmpty = Self.activeInstances == 0
                Self.lifecycleLock.unlock()
                if stillEmpty { Darwin.exit(0) }
            }
        }
    }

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
        // 若访达异常同时挂载了多个本扩展进程，仅允许首个实例响应本次右键菜单，防止菜单整组重复出现。
        let signature = selection.menuSignature(menuKind: Int(menuKind.rawValue))
        if let store = try? FinderStore.shared(), !store.claimMenuPresentation(signature: signature) {
            return nil
        }
        var menu: NSMenu?
        onMain {
            autoreleasepool {
                do {
                    let prefs = try FinderStore.shared().preferences()
                    menu = FinderMenu.make(for: selection, preferences: prefs) { title, action in
                        let item = NSMenuItem(title: title, action: #selector(self.performMenuAction(_:)), keyEquivalent: "")
                        item.target = self
                        item.tag = self.registerAction(BoundMenuAction(action: action, selection: selection))
                        return item
                    }
                } catch {
                    let fallback = NSMenu()
                    fallback.addItem(withTitle: "右键助手设置…", action: #selector(self.showSettings), keyEquivalent: "").target = self
                    menu = fallback
                }
            }
        }
        return menu
    }

    /// 为每个菜单项独立绑定其生成时的选区快照，避免访达交叉请求其他菜单类型时覆盖多选状态。
    @MainActor private func registerAction(_ binding: BoundMenuAction) -> Int {
        let tag = nextTag
        nextTag += 1
        actions[tag] = binding
        actionOrder.append(tag)
        if actionOrder.count > Self.maxRetainedActions {
            let overflow = actionOrder.count - Self.maxRetainedActions
            for expired in actionOrder.prefix(overflow) {
                actions.removeValue(forKey: expired)
            }
            actionOrder.removeFirst(overflow)
        }
        return tag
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
        // 访达仅在菜单回调同步期间保证 selectedItemURLs() 有效，因此在切主线程前立即快照。
        let liveItems = FIFinderSyncController.default().selectedItemURLs() ?? []
        onMain { self.perform(sender.tag, liveItems: liveItems) }
    }

    @MainActor private func perform(_ tag: Int, liveItems: [URL]) {
        guard let binding = actions[tag] else { return }
        let selection = binding.selection.resolved(liveItems: liveItems)
        do {
            switch binding.action {
            case .copyPaths, .copyNames:
                let board = NSPasteboard.general
                board.clearContents()
                guard board.setString(selection.copiedText(paths: binding.action == .copyPaths), forType: .string) else {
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
