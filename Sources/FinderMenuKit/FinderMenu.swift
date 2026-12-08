import AppKit

package enum FinderMenuAction: Equatable {
    case copyPaths, copyNames, perform(FinderCommand)
}

@MainActor
package enum FinderMenu {
    package static func make(for selection: FinderSelection, preferences: FinderPreferences,
                             item: (String, FinderMenuAction) -> NSMenuItem) -> NSMenu? {
        guard preferences.enabled else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: FinderMenuAction, to parent: NSMenu) {
            let entry = item(title, action)
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            parent.addItem(entry)
        }
        func submenu(_ title: String, _ symbol: String) -> NSMenu {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            entry.submenu = NSMenu(title: title)
            menu.addItem(entry)
            return entry.submenu!
        }
        if preferences.copyPaths { add("拷贝路径", "link", .copyPaths, to: menu) }
        if preferences.copyNames { add("复制文件名", "document.on.document", .copyNames, to: menu) }
        if preferences.sendToPhone, !selection.isContainer {
            add("快传到手机", "iphone.radiowaves.left.and.right", .perform(.sendToPhone), to: menu)
        }
        if preferences.openWith {
            func addApp(_ app: FinderApplication, to parent: NSMenu) {
                let entry = item("用 \(app.name) 打开", .perform(.openApplication(app.id)))
                if let url = app.url {
                    let icon = NSWorkspace.shared.icon(forFile: url.path)
                    icon.size = NSSize(width: 16, height: 16)
                    entry.image = icon
                }
                parent.addItem(entry)
            }
            for app in preferences.applications where app.pinned { addApp(app, to: menu) }
            let other = preferences.applications.filter { !$0.pinned }
            if other.isEmpty {
                add("指定软件打开…", "macwindow", .perform(.chooseApplication), to: menu)
            } else {
                let apps = submenu("指定软件打开", "macwindow")
                for app in other { addApp(app, to: apps) }
                apps.addItem(.separator())
                add("其他软件…", "ellipsis", .perform(.chooseApplication), to: apps)
            }
        }
        if preferences.newFile, !preferences.templates.isEmpty, selection.creationDirectory != nil {
            let files = submenu("新建文件", "document.badge.plus")
            for type in FinderFileTemplate.allCases where preferences.templates.contains(type) {
                add("\(type.title) (.\(type.rawValue))", "document", .perform(.create(type)), to: files)
            }
        }
        return menu.items.isEmpty ? nil : menu
    }
}
