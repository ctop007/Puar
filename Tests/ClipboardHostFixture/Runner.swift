import AppKit
import ApplicationServices
import Carbon
import QuartzCore

enum ProofError: Error { case failed(String) }

@main @MainActor
final class FixtureRunner: NSObject, NSApplicationDelegate {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    let editorBundle = URL(fileURLWithPath: CommandLine.arguments[2])
    let board = NSPasteboard.withUniqueName()
    var controller: ClipboardController!
    var shortcuts: Shortcuts!
    var results: [String: Any] = [:]
    var carbonCalls = 0
    var testTrigger: ClipInvocation?
    var previousApp: NSRunningApplication?
    var scopedDefaults: UserDefaults!
    let domain = "com.shoubian.fixture." + UUID().uuidString

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = FixtureRunner()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        previousApp = NSWorkspace.shared.frontmostApplication
        Task { @MainActor in
            do { try await run(); results["passed"] = true }
            catch { results["passed"] = false; results["failure"] = String(describing: error) }
            shortcuts?.shutdown()
            controller?.shutdown()
            board.releaseGlobally()
            scopedDefaults?.removePersistentDomain(forName: domain)
            try? Data().write(to: folder.appendingPathComponent("exit"))
            if !CommandLine.arguments.contains("--history-load") { _ = previousApp?.activate(options: []) }
            let data = try! JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
            try? data.write(to: folder.appendingPathComponent("result.json"), options: .atomic)
            NSApp.terminate(nil)
        }
    }
    private func state() -> [String: Any] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("state.json")) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
    private func wait(_ label: String, seconds: TimeInterval = 3, until: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !until() {
            if Date() > end { throw ProofError.failed(label) }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
    }
    private func require(_ condition: Bool, _ label: String) throws {
        if !condition { throw ProofError.failed(label) }
    }
    private var panel: NSWindow? { NSApp.windows.first { $0.title == "快捷剪贴板" && $0.isVisible } }
    private func panelKey(_ code: UInt16, text: String, modifiers: NSEvent.ModifierFlags = []) throws {
        guard let panel = panel?.childWindows?.first(where: { $0.isKeyWindow }) ?? panel, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
        else { throw ProofError.failed("panel event") }
        NSApp.postEvent(event, atStart: false)
    }
    private func displayPanel() {
        if let testTrigger { controller.show(invocation: testTrigger) } else { controller.show() }
    }
    private func run() async throws {
        let copy = ["桌面端发布说明", "这次更新改进了导出与恢复。", "发布前请逐项核对。", "核对安装包、签名与版本号。", "保留上一次可用配置，确认恢复步骤。", "归档本次联调记录，并附上验收结果。", "签名通过后，准备内部测试包。", "若发布中断，从已核验的包重新开始。", "回到发布清单，补齐本次交付记录。"].joined(separator: "\n")
        let database = folder.appendingPathComponent("clipboard.sqlite")
        let repo = ClipRepository(url: database)
        try repo.record(copy, source: "备忘录", now: Date(), days: 7, limit: 200)
        scopedDefaults = UserDefaults(suiteName: domain)!
        controller = ClipboardController(defaults: scopedDefaults, pasteboard: board, database: database)
        if CommandLine.arguments.contains("--history-load") {
            try await measureHistoryLoad(repository: repo)
            return
        }
        if CommandLine.arguments.contains("--panel-only") || CommandLine.arguments.contains("--flow-only") {
            let screens = ClipScreen.connected
            guard let screen = screens.first, let anchor = ClipAnchor.resolve(caret: nil, selectionLength: nil, pointer: CGPoint(x: screen.visible.midX, y: screen.visible.midY), screens: screens) else { throw ProofError.failed("屏幕不可用") }
            testTrigger = ClipInvocation(app: nil, element: nil, range: nil, anchor: anchor, canTargetPaste: false)
            results["triggerScope"] = "isolated native panel; injected trigger snapshot"
            if CommandLine.arguments.contains("--flow-only") { NSApp.activate(ignoringOtherApps: true) }
            try await verifyFlows(copy: copy, repo: repo)
            if CommandLine.arguments.contains("--panel-only") { try await measureHotPopup(editor: nil, repo: repo, sample: copy) }
            return
        }
        shortcuts = Shortcuts(defaults: scopedDefaults)
        shortcuts.invoke = { [weak self] action in
            if action == .clipboard { self?.carbonCalls += 1; self?.controller.show() }
        }
        let registered = shortcuts.set(.clipboard, KeyChord(code: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey), label: "V"), persist: false)
        results["carbonRegistered"] = registered
        results["axTrusted"] = AXIsProcessTrusted()
        results["postEventAccess"] = CGPreflightPostEventAccess()
        results["screens"] = NSScreen.screens.map { ["scale": $0.backingScaleFactor, "frame": NSStringFromRect($0.frame), "visible": NSStringFromRect($0.visibleFrame)] as [String: Any] }
        let open = NSWorkspace.OpenConfiguration()
        open.arguments = [folder.path, board.name.rawValue]
        open.activates = true
        open.createsNewApplicationInstance = true
        let editor = try await NSWorkspace.shared.openApplication(at: editorBundle, configuration: open)
        NSApp.yieldActivation(to: editor)
        _ = editor.activate(options: [.activateAllWindows])
        try await wait("外部输入框未获焦点", seconds: 8) {
            let s = self.state()
            return editor.isActive && s["key"] as? Bool == true && s["firstResponder"] as? Bool == true && s["pid"] as? Int32 == editor.processIdentifier
        }
        let origin = state()
        guard let c = origin["caret"] as? [CGFloat], c.count == 4 else { throw ProofError.failed("fixture caret") }
        let caret = CGRect(x: c[0], y: c[1], width: c[2], height: c[3])
        try require(caret.height >= 4 && origin["text"] as? String == "会议链接：", "合成文本编辑器未返回真实插入点")
        let pointer = NSEvent.mouseLocation
        results["cursorToCaretPoints"] = hypot(pointer.x - caret.midX, pointer.y - caret.midY)
        try require(hypot(pointer.x - caret.midX, pointer.y - caret.midY) > 100, "指针和输入光标过近")
        guard let trigger = ClipInvocation.capture(), trigger.app?.processIdentifier == editor.processIdentifier else { throw ProofError.failed("trigger owner") }
        results["anchor"] = trigger.anchor.atCaret ? "AX insertion point" : "trigger pointer"
        if trigger.anchor.atCaret {
            try require(abs(trigger.anchor.rect.minX - caret.minX) < 6 && abs(trigger.anchor.rect.midY - caret.midY) < 8, "AX 几何和原生输入框不符")
        } else {
            try require(hypot(trigger.anchor.rect.midX-pointer.x, trigger.anchor.rect.midY-pointer.y) < 8, "指针回退位置不符")
        }
        let baseline = board.changeCount
        if registered && CGPreflightPostEventAccess() {
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                e?.flags = [.maskControl, .maskAlternate]
                e?.postToPid(editor.processIdentifier)
            }
            try? await wait("pid-targeted test chord", seconds: 1) { self.carbonCalls > 0 }
        }
        results["carbonCallbackReceived"] = carbonCalls > 0
        // Reuse the recorded trigger. A second capture would intentionally observe any
        // pointer movement that took place while probing shortcut registration.
        if carbonCalls == 0 { controller.show(invocation: trigger) }
        try await wait("剪贴板弹窗未出现") { self.panel != nil && self.controller.history.count == 1 }
        guard let p = panel else { throw ProofError.failed("panel") }
        let expected = trigger.anchor.panelFrame(height: p.frame.height)
        try require(abs(p.frame.minX - expected.minX) < 4 && abs(p.frame.minY - expected.minY) < 4, "实际弹窗与触发位置不同")
        try require(p.screen?.frame == trigger.anchor.screen.frame, "弹窗不在触发目标所属屏幕")
        results["nativePanelPosition"] = NSStringFromRect(p.frame)
        results["nativePanelScreen"] = NSStringFromRect(p.screen?.frame ?? .zero)
        try panelKey(49, text: " ")
        try await Task.sleep(nanoseconds: 180_000_000)
        let preview = p.childWindows?.first as? ClipPreviewPanel
        try require(preview?.isVisible == true && p.frame == expected, "预览应独立显示，来源面板应保持原位")
        try panelKey(53, text: "\u{1b}")
        try await wait("Esc 未收回预览") { self.panel != nil && preview?.isVisible == false }
        try panelKey(53, text: "\u{1b}")
        try await wait("Esc 未关闭窗口") { self.panel == nil }
        try await wait("原输入框焦点未归还") { self.state()["key"] as? Bool == true && self.state()["firstResponder"] as? Bool == true }
        try require(board.changeCount == baseline, "取消改变了私有剪贴板")
        results["previewEscapeAndFocus"] = true
        controller.show()
        try await wait("copy panel") { self.panel != nil }
        try panelKey(36, text: "\r")
        try await wait("回车复制未完成") { self.board.string(forType: .string) == copy && self.panel == nil }
        try await Task.sleep(nanoseconds: 200_000_000)
        try require(state()["text"] as? String == origin["text"] as? String, "默认复制改写了输入框")
        try require(state()["firstResponder"] as? Bool == true, "复制后输入焦点错误")
        results["returnCopiesNineLinesAndPreservesDraft"] = true
        controller.setPreference(true, key: ClipPref.paste)
        let safeTarget = ClipInvocation.capture()?.validPasteTarget() == true
        controller.show()
        try await wait("direct paste panel") { self.panel != nil }
        try panelKey(36, text: "\r")
        try await wait("direct paste dismiss") { self.panel == nil }
        if safeTarget {
            try await wait("直接粘贴未送达外部合成输入框") { self.state()["text"] as? String == "会议链接：" + copy }
            results["directPaste"] = "verified in external editor"
        } else {
            try await Task.sleep(nanoseconds: 250_000_000)
            try require(state()["text"] as? String == "会议链接：" && board.string(forType: .string) == copy, "安全降级失败")
            results["directPaste"] = "copied safely; external input permission or target unavailable"
        }
        try await verifyFlows(copy: copy, repo: repo)
        try await verifyPrivateCapture(editor: editor)
    }
}

private extension FixtureRunner {
    func descendants<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants(type, in: $0) }
    }

    func chooseAction(_ title: String, click button: NSButton? = nil) async throws {
        var chosen = false
        let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu, let item = menu.item(withTitle: title) else { return }
                let timer = Timer(timeInterval: 0.12, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        menu.cancelTrackingWithoutAnimation()
                        guard let action = item.action else { return }
                        chosen = NSApp.sendAction(action, to: item.target, from: item)
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        if let button, let panel {
            // Click inside the upper edge of the target, outside the ellipsis glyph.
            let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.maxY - 2), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw ProofError.failed("窗口点击") }
                NSApp.postEvent(event, atStart: false)
            }
        } else { try panelKey(36, text: "\r", modifiers: .control) }
        try await wait("未触发所选行操作 " + title) { chosen }
    }

    func captureAppearance(_ name: NSAppearance.Name, label: String, panel: NSWindow) async throws {
        guard let view = panel.contentView else { throw ProofError.failed("panel drawing") }
        panel.appearance = NSAppearance(named: name)
        try await Task.sleep(nanoseconds: 200_000_000)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw ProofError.failed("bitmap") }
        view.cacheDisplay(in: view.bounds, to: rep)
        // Vibrancy is normally composited by WindowServer. Flatten this view-only
        // capture against its semantic background to keep the exported PNG opaque.
        let size = view.bounds.size
        let scale = max(2, panel.backingScaleFactor)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw ProofError.failed("Retina bitmap") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: scale, y: scale)
        panel.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            view.bounds.fill()
            rep.draw(in: view.bounds)
        }
        NSGraphicsContext.restoreGraphicsState()
        bitmap.size = size
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw ProofError.failed("PNG") }
        try png.write(to: folder.appendingPathComponent(label + ".png"), options: .atomic)
    }

    func verifyFlows(copy: String, repo: ClipRepository) async throws {
        controller.setPreference(false, key: ClipPref.paste)
        let now = Date()
        try repo.record("收尾待办事项\n检查安装包与版本号，归档本轮验收记录。", source: "文本编辑", now: now.addingTimeInterval(-200), days: 7, limit: 200)
        try repo.record("会前准备\n请带上发布清单与验收记录。", source: "邮件", now: now.addingTimeInterval(-3600), days: 7, limit: 200)
        try repo.record("周五产品评审\nhttps://meet.example/review/friday\n核对议程", source: "Safari", now: now, days: 7, limit: 200)
        let capture = CaptureController(translationClient: { throw TranslationError.missingKey })
        let organizer = OrganizerController(database: folder.appendingPathComponent("organizer.sqlite"))
        var transferred = ""
        controller.onTranslate = { value, callback in
            transferred = value
            capture.translateText(value, onReturn: callback)
        }
        controller.onTodo = { value, callback in
            transferred = value
            organizer.draft(value, returnToCaller: callback)
        }
        displayPanel()
        try await wait("四行合成记录未加载") { self.panel != nil && self.controller.history.count == 4 }
        guard let panel, let table = descendants(NSTableView.self, in: panel.contentView).first,
              let search = descendants(NSSearchField.self, in: panel.contentView).first else { throw ProofError.failed("panel controls") }
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        try panelKey(125, text: "\u{f701}")
        try await wait("方向键选择第二行失败") { table.selectedRow == 1 }
        let tableFrame = table.convert(table.rect(ofRow: 1), to: panel.contentView)
        results["rowHeightPoints"] = tableFrame.height
        let selectedID = controller.history[1].id
        try require(controller.history[1].text == copy, "第二条完整文字错误")
        if let cell = table.view(atColumn: 0, row: 1, makeIfNecessary: true) {
            let labels = descendants(NSTextField.self, in: cell)
            guard let title = labels.first(where: { $0.stringValue == "桌面端发布说明" }),
                  let preview = labels.first(where: { $0.stringValue.contains("改进了导出") }) else { throw ProofError.failed("标题或摘要缺失") }
            try require(title.frame.width >= 75 && preview.frame.width >= 120 && !title.frame.intersects(preview.frame), "标题、摘要宽度或约束错误")
            results["titleWidthPoints"] = title.frame.width
            results["previewWidthPoints"] = preview.frame.width
        } else { throw ProofError.failed("所选行没有实际 cell") }
        try await captureAppearance(.aqua, label: "light", panel: panel)
        try await captureAppearance(.darkAqua, label: "dark", panel: panel)
        try require(table.selectedRow == 1, "截图时选中记录发生变化")
        if let rowView = table.rowView(atRow: 1, makeIfNecessary: true), let cell = rowView.view(atColumn: 0) as? NSView {
            let more = descendants(NSButton.self, in: cell).first
            try require(rowView.isSelected && more?.isHidden == false, "选中行无可见操作按钮")
            results["selectedActionButtonSize"] = NSStringFromSize(more?.frame.size ?? .zero)
            try require((more?.frame.height ?? 0) >= 22, "更多操作的点击区域过窄")
        }
        results["appearanceSelectedRow"] = table.selectedRow + 1
        panel.appearance = nil
        if CommandLine.arguments.contains("--panel-only") {
            guard let cell = table.view(atColumn: 0, row: 1, makeIfNecessary: true),
                  let more = descendants(NSButton.self, in: cell).first else { throw ProofError.failed("所选行按钮缺失") }
            try await chooseAction("翻译所选文本", click: more)
            do {
                try await wait("选中行按钮未打开翻译") { NSApp.windows.contains { $0.title == "文本翻译" && $0.isVisible } }
            } catch {
                let windows = NSApp.windows.filter(\.isVisible).map(\.title)
                throw ProofError.failed("行菜单翻译未打开：已传文本=\(!transferred.isEmpty)，面板可见=\(panel.isVisible)，选中行=\(table.selectedRow)，状态=\(controller.status)，窗口=\(windows)")
            }
            try require(transferred == copy, "鼠标操作未发送选中全文")
            NSApp.windows.first { $0.title == "文本翻译" && $0.isVisible }?.close()
            try await wait("翻译未返回原行") { self.panel === panel && table.selectedRow == 1 }
            results["nativeRowActionHitFromButtonEdge"] = true
            // Start a new isolated interaction after the translation window completes its close.
            controller.dismiss(returnFocus: false)
            try await Task.sleep(nanoseconds: 250_000_000)
            displayPanel()
            try await wait("独立重开没有拿到列表焦点") { self.panel === panel && panel.firstResponder === table && panel.isKeyWindow }
            guard let popup = table.delegate as? ClipPopup,
                  let space = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                      windowNumber: panel.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)
            else { throw ProofError.failed("无法设置真实面板事件") }
            search.stringValue = "核对"
            popup.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
            try require(table.numberOfRows == 2, "重开前的筛选未生效")
            table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
            try require(popup.handle(space), "列表空格没有触发预览")
            do {
                try await wait("重开前的预览未展开") { self.descendants(NSTextView.self, in: panel.childWindows?.first?.contentView).contains { !$0.isEditable && !$0.isHiddenOrHasHiddenAncestor && $0.string == copy } }
            } catch {
                throw ProofError.failed("重开前预览: visible=\(panel.isVisible), key=\(panel.isKeyWindow), tableFocus=\(panel.firstResponder === table), fieldEditor=\(search.currentEditor() != nil), row=\(table.selectedRow), height=\(panel.frame.height)")
            }
            let previousScreen = panel.screen?.frame
            controller.dismiss(returnFocus: false)
            let screens = ClipScreen.connected
            guard let screen = screens.first(where: { $0.frame != previousScreen }) ?? screens.first,
                  let fresh = ClipAnchor.resolve(caret: nil, selectionLength: nil, pointer: CGPoint(x: screen.visible.midX, y: screen.visible.midY), screens: screens) else {
                throw ProofError.failed("重开目标屏不可用")
            }
            controller.show(invocation: ClipInvocation(app: nil, element: nil, range: nil, anchor: fresh, canTargetPaste: false))
            try await wait("重开未恢复默认状态") {
                let expected = fresh.panelFrame(height: panel.frame.height)
                return self.panel === panel && abs(panel.frame.minX - expected.minX) <= 1 && abs(panel.frame.minY - expected.minY) <= 1 &&
                panel.screen?.frame == screen.frame &&
                table.selectedRow == 0 && table.numberOfRows == 4 && search.stringValue.isEmpty && panel.firstResponder === table
            }
            panel.makeFirstResponder(search)
            guard let editor = search.currentEditor() as? NSTextView,
                  let container = search.superview,
                  let lens = container.subviews.compactMap({ $0 as? NSImageView }).first else {
                throw ProofError.failed("搜索框缺少正在编辑的文字或搜索图标")
            }
            editor.insertText("3435", replacementRange: NSRange(location: NSNotFound, length: 0))
            try await wait("搜索框未显示输入的 3435") { search.stringValue == "3435" && table.numberOfRows == 0 }
            panel.contentView?.layoutSubtreeIfNeeded()
            let clearance = editor.convert(editor.bounds, to: container).minX - lens.frame.maxX
            try require(clearance >= 3, "搜索文字与图标间距不足")
            results["searchEditorGapPoints"] = clearance
            try await captureAppearance(.aqua, label: "search-light", panel: panel)
            try await captureAppearance(.darkAqua, label: "search-dark", panel: panel)
            results["warmReopenResetsSearchSelectionPreviewAndUsesNewScreen"] = true
            controller.dismiss(returnFocus: false)
            capture.shutdown()
            return
        }
        panel.makeFirstResponder(search)
        (search.currentEditor() as? NSTextView)?.insertText("核对", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await wait("搜索没有筛选到两条") { table.numberOfRows == 2 && search.stringValue == "核对" }
        try panelKey(125, text: "\u{f701}")
        try await wait("结果焦点没有返回") { panel.firstResponder === table }
        if table.selectedRow != 1 { try panelKey(125, text: "\u{f701}") }
        try await wait("筛选后选中项错误") { table.selectedRow == 1 }
        let savedFrame = panel.frame
        func checkReturn() async throws {
            try await wait("未返回原剪贴板") { self.panel === panel && panel.isKeyWindow }
            try require(search.stringValue == "核对" && table.selectedRow == 1 && table.numberOfRows == 2 && panel.frame == savedFrame, "返回后未保留查询、选中行或原屏幕位置")
            try require(controller.rows(snippets: false, query: search.stringValue)[1].id == selectedID, "返回后稳定编号变化")
        }
        guard let cell = table.view(atColumn: 0, row: 1, makeIfNecessary: true),
              let more = descendants(NSButton.self, in: cell).first else { throw ProofError.failed("选中行按钮缺失") }
        try await chooseAction("翻译所选文本", click: more)
        results["nativeRowActionHitFromButtonEdge"] = true
        try await wait("真实翻译窗口未打开") { NSApp.windows.contains { $0.title == "文本翻译" && $0.isVisible } }
        guard let translation = NSApp.windows.first(where: { $0.title == "文本翻译" && $0.isVisible }) else { throw ProofError.failed("translation") }
        try require(transferred == copy, "翻译入口原文不完整")
        translation.close()
        try await checkReturn()
        results["translationReturnsToSameQueryRowAnchor"] = true
        try await chooseAction("新建待办…")
        try await wait("真实待办草稿未打开") { NSApp.windows.contains { $0.title == "从剪贴记录新建待办" && $0.isVisible } }
        guard let todo = NSApp.windows.first(where: { $0.title == "从剪贴记录新建待办" && $0.isVisible }) else { throw ProofError.failed("todo") }
        try require(transferred == copy && organizer.items.isEmpty, "待办草稿自动写入或原文不完整")
        todo.close()
        try await checkReturn()
        try require(organizer.items.isEmpty, "取消草稿产生待办")
        results["todoCancelReturnsToSameQueryRowAnchor"] = true
        try await chooseAction("收藏为片段")
        try await wait("收藏未落库") { self.controller.snippets.first?.text == copy && table.numberOfRows == 1 }
        try require(controller.snippets.first?.group == "常用", "片段分类错误")
        results["favoriteNineLines"] = true
        try await chooseAction("编辑片段…")
        try await wait("片段编辑器没有打开") { NSApp.windows.contains { $0.title == "编辑片段" && $0.isVisible } }
        guard let editor = NSApp.windows.first(where: { $0.title == "编辑片段" && $0.isVisible }) else { throw ProofError.failed("片段编辑窗口") }
        var titleEditor: NSTextView?
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(100))
            if let field = editor.firstResponder as? NSTextView, field.isFieldEditor && field.string.isEmpty {
                titleEditor = field; break
            }
            editor.selectNextKeyView(nil)
        }
        guard let textEditor = titleEditor else { throw ProofError.failed("Tab 顺序中找不到空的片段名称输入框") }
        textEditor.insertText("发布签名", replacementRange: NSRange(location: 0, length: textEditor.string.utf16.count))
        editor.makeFirstResponder(nil)
        guard let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: editor.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
        else { throw ProofError.failed("保存快捷键") }
        NSApp.postEvent(enter, atStart: false)
        try await wait("编辑片段后没有保存和返回原面板") { self.panel === panel && self.controller.snippets.first?.name == "发布签名" }
        try require(try repo.items(snippets: true).first?.text == copy, "改名后九行正文不完整")
        results["renameSnippetAndReadBack"] = true
        controller.showSettings()
        try await wait("剪贴板设置未打开") { NSApp.windows.contains { $0.title == "剪贴板设置" && $0.isVisible } }
        guard let settings = NSApp.windows.first(where: { $0.title == "剪贴板设置" && $0.isVisible }) else { throw ProofError.failed("settings") }
        controller.confirmClear(from: settings)
        try await wait("清除确认未出现") { settings.attachedSheet != nil }
        try require(settings.attachedSheet?.defaultButtonCell?.title == "取消", "清除确认默认控件不是取消")
        guard let sheet = settings.attachedSheet else { throw ProofError.failed("clear sheet") }
        let buttons = descendants(NSButton.self, in: sheet.contentView)
        guard let clear = buttons.first(where: { $0.title == "清空历史" }) else { throw ProofError.failed("clear button") }
        clear.performClick(nil)
        try await wait("历史未清空") { self.controller.history.isEmpty && settings.attachedSheet == nil }
        let stored = try repo.items(snippets: true)
        try require(stored.count == 1 && stored[0].text == copy && stored[0].group == "常用", "清空历史后片段受损")
        results["clearHistoryPreservesSnippet"] = true
        settings.close()
        displayPanel()
        try await wait("历史清空后面板未重开") { self.panel != nil }
        guard let fresh = self.panel else { throw ProofError.failed("空历史面板") }
        func sheetButton(_ title: String) async throws {
            try await wait("确认面板未显示") { fresh.attachedSheet != nil }
            guard let target = descendants(NSButton.self, in: fresh.attachedSheet?.contentView).first(where: { $0.title == title })
            else { throw ProofError.failed("未找到确认按钮 " + title) }
            target.performClick(nil)
            try await wait("确认面板未关闭") { fresh.attachedSheet == nil }
        }
        try panelKey(36, text: "\r"); try await sheetButton("取消")
        try require(!controller.historyEnabled, "取消首次启用未生效")
        try panelKey(36, text: "\r"); try await sheetButton("启用历史")
        try await wait("确认后历史仍未启用") { self.controller.historyEnabled }
        try panelKey(36, text: "\r")
        try await wait("从空历史未进入片段") {
            descendants(NSSegmentedControl.self, in: fresh.contentView).first?.selectedSegment == 1
        }
        try await chooseAction("删除片段…"); try await sheetButton("取消")
        try require(try repo.items(snippets: true).count == 1, "取消删除改写了片段")
        try await chooseAction("删除片段…"); try await sheetButton("删除片段")
        try await wait("片段未删除") { self.controller.snippets.isEmpty }
        try require(try repo.items(snippets: true).isEmpty, "重读资料库仍有被删除的片段")
        results["firstEnableCancelAndConfirmEmptyHistoryOpensSnippets"] = true
        results["deleteSnippetCancelThenConfirm"] = true
        controller.dismiss(returnFocus: true)
        controller.setPreference(false, key: ClipPref.history)
        capture.shutdown()
    }
}

private extension FixtureRunner {
    func verifyPrivateCapture(editor: NSRunningApplication) async throws {
        _ = editor.activate(options: [])
        try await wait("合成外部编辑器未激活") { editor.isActive }
        func write(_ value: String, protected: Bool = false) {
            let item = NSPasteboardItem()
            item.setString(value, forType: .string)
            if protected { item.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
            board.clearContents()
            board.writeObjects([item])
            controller.poll()
        }
        write("启用以前的合成快照")
        controller.setPreference(true, key: ClipPref.history)
        controller.poll()
        write("符合采集条件的合成纯文本")
        try await wait("私有粘贴板未记录新文本") { self.controller.history.first?.text == "符合采集条件的合成纯文本" }
        write("受保护的合成文本", protected: true)
        controller.setPreference(true, key: ClipPref.paused)
        write("暂停中的合成文本")
        controller.setPreference(false, key: ClipPref.paused)
        controller.poll()
        controller.setPreference(editor.bundleIdentifier ?? "com.shoubian.fixture.ClipboardEditor", key: ClipPref.excluded)
        write("排除应用中的合成文本")
        controller.setPreference("", key: ClipPref.excluded)
        write("恢复后的合成文本")
        try await wait("恢复后的新记录未写入") { self.controller.history.first?.text == "恢复后的合成文本" }
        try require(controller.history.map(\.text) == ["恢复后的合成文本", "符合采集条件的合成纯文本"], "暂停、敏感类型或排除规则失效")
        controller.setPreference(false, key: ClipPref.history)
        results["privatePasteboardOptInPauseExclusionsConcealedType"] = true
    }
    func footprint() throws -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        try require(status == KERN_SUCCESS, "本进程物理内存采样失败")
        return info.phys_footprint
    }
    func measureHotPopup(editor: NSRunningApplication?, repo: ClipRepository, sample: String) async throws {
        let now = Date()
        for (index, value) in [sample, "会议链接\nhttps://example.invalid", "会前准备", "验收记录"].enumerated() {
            try repo.record(value, source: "合成样本", now: now.addingTimeInterval(Double(index)), days: 7, limit: 200)
        }
        controller.refresh()
        try await wait("性能样本未就绪") { self.controller.history.first?.text == "验收记录" && (editor?.isActive ?? true) }
        // Warm the view and the sample database before recording show-to-interactive costs.
        displayPanel()
        try await wait("首次预热打开") { self.panel?.isKeyWindow == true }
        controller.dismiss(returnFocus: true)
        try await Task.sleep(nanoseconds: 500_000_000)
        let before = try footprint()
        var samples = [Double]()
        weak var lastPopup: ClipPopup?
        for _ in 0..<30 {
            if let editor, !editor.isActive {
                NSApp.yieldActivation(to: editor)
                _ = editor.activate(options: [.activateAllWindows])
                try await wait("合成窗口无法重新获得焦点，已停止计时") { editor.isActive }
            }
            let start = ProcessInfo.processInfo.systemUptime
            displayPanel()
            try await wait("计时窗口未成为键盘目标") { self.panel?.isKeyWindow == true && self.panel?.firstResponder is NSTableView }
            panel?.contentView?.layoutSubtreeIfNeeded()
            panel?.displayIfNeeded()
            CATransaction.flush()
            lastPopup = (panel?.firstResponder as? NSTableView)?.delegate as? ClipPopup
            samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            controller.dismiss(returnFocus: true)
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let values = samples.sorted()
        results["hotPopupMilliseconds"] = ["samples": samples, "p50": values[14], "p95": values[28],
            "method": (testTrigger == nil ? "production show() with live external context" : "production show(invocation:) with injected trigger snapshot") + " to key NSPanel, table first responder and AppKit display transaction flush; sampled local monotonic clock"] as [String: Any]
        let peak = try footprint()
        _ = previousApp?.activate(options: [])
        try Data().write(to: folder.appendingPathComponent("exit"))
        let preview = try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
        try preview.write(to: folder.appendingPathComponent("before-idle.json"), options: .atomic)
        try await Task.sleep(nanoseconds: 60_000_000_000)
        let after = try footprint()
        try require(lastPopup == nil, "空闲后仍保留已关闭的剪贴面板")
        results["idlePanelReleased"] = true
        results["fixtureFootprintMiB"] = ["before": Double(before)/1048576, "after30Cycles": Double(peak)/1048576,
            "after60sIdle": Double(after)/1048576, "deltaAfterIdle": (Double(after)-Double(before))/1048576]
    }
}
