import AppKit

package enum FinderMenuAction: Equatable {
    case copyPaths, copyNames, perform(FinderCommand)
}

@MainActor
package enum FinderMenu {
    private static var symbolCache = [String: NSImage]()

    private static func menuSymbol(_ name: String, appearance: NSAppearance) -> NSImage? {
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let cacheKey = "\(name)|\(isDark ? "dark" : "light")"
        if let cached = symbolCache[cacheKey] { return cached }
        return autoreleasepool {
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
            guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) else { return nil }
            // 访达跨进程接收菜单后可能直接显示位图。每次打开菜单时按当前外观写入前景色。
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
            ) else { return symbol }
            rep.size = canvasSize
            guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return symbol }
            NSGraphicsContext.saveGraphicsState()
            appearance.performAsCurrentDrawingAppearance {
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
                symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
                NSColor.labelColor.setFill()
                NSRect(origin: .zero, size: canvasSize).fill(using: .sourceIn)
            }
            NSGraphicsContext.restoreGraphicsState()
            let image = NSImage(size: canvasSize)
            image.addRepresentation(rep)
            image.isTemplate = false
            if symbolCache.count >= 32 { symbolCache.removeAll() }
            symbolCache[cacheKey] = image
            return image
        }
    }

    package static func make(for selection: FinderSelection, preferences: FinderPreferences,
                             appearance: NSAppearance? = nil,
                             item: (String, FinderMenuAction) -> NSMenuItem) -> NSMenu? {
        guard preferences.enabled else { return nil }
        // FinderSync 回调没有对应的视图绘制上下文，按本次菜单请求获取应用的有效外观。
        let menuAppearance = appearance ?? NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: FinderMenuAction, to parent: NSMenu) {
            let entry = item(title, action)
            entry.image = menuSymbol(symbol, appearance: menuAppearance)
            parent.addItem(entry)
        }
        func submenu(_ title: String, _ symbol: String) -> NSMenu {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            entry.image = menuSymbol(symbol, appearance: menuAppearance)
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
