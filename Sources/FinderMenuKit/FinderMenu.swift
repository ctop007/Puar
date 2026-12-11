import AppKit

package enum FinderMenuAction: Equatable {
    case copyPaths, copyNames, perform(FinderCommand)
}

@MainActor
package enum FinderMenu {
    private static func templateSymbol(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        // 访达扩展通过跨进程归档传递菜单图标，直接传 SF Symbol 在深色主题下可能丢失模板标记并显示为黑色；
        // 渲染为 2x 标准位图并显式启用 isTemplate，确保浅色、深色及悬停高亮态均由访达自动着色。
        let canvasSize = NSSize(width: 16, height: 16)
        let scale = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(canvasSize.width) * scale,
            pixelsHigh: Int(canvasSize.height) * scale,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            symbol.isTemplate = true
            return symbol
        }
        rep.size = canvasSize
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            let sourceSize = symbol.size
            let maxSide = max(sourceSize.width, sourceSize.height, 1)
            let targetSide: CGFloat = 15
            let factor = min(1, targetSide / maxSide)
            let drawSize = NSSize(width: sourceSize.width * factor, height: sourceSize.height * factor)
            let drawRect = NSRect(
                x: (canvasSize.width - drawSize.width) / 2,
                y: (canvasSize.height - drawSize.height) / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: canvasSize)
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }

    package static func make(for selection: FinderSelection, preferences: FinderPreferences,
                             item: (String, FinderMenuAction) -> NSMenuItem) -> NSMenu? {
        guard preferences.enabled else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: FinderMenuAction, to parent: NSMenu) {
            let entry = item(title, action)
            entry.image = templateSymbol(symbol)
            parent.addItem(entry)
        }
        func submenu(_ title: String, _ symbol: String) -> NSMenu {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            entry.image = templateSymbol(symbol)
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
