import AppKit
import ApplicationServices
import QuartzCore
import Carbon
import XCTest
@testable import Shoubian

final class ClipboardAXHostTests: XCTestCase {
    @MainActor
    func testFocusedSyntheticEditorAXRangeSetsRealPanelOnCaretDisplay() async throws {
        guard let path = ProcessInfo.processInfo.environment["SHOUBIAN_CLIPBOARD_TEST_EDITOR"] else {
            throw XCTSkip("使用 script/verify_clipboard_host.sh --ax 单独运行跨进程样例。")
        }
        guard AXIsProcessTrusted() else { throw XCTSkip("当前 XCTest 宿主未获辅助功能授权。") }
        guard CGPreflightPostEventAccess() else { throw XCTSkip("当前 XCTest 宿主未获事件投递授权。") }
        let bundle = URL(fileURLWithPath: path)
        XCTAssertEqual(Bundle(url: bundle)?.bundleIdentifier, "com.shoubian.fixture.ClipboardEditor")
        guard Bundle(url: bundle)?.bundleIdentifier == "com.shoubian.fixture.ClipboardEditor" else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shoubian-ax-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("edge"))
        let board = NSPasteboard.withUniqueName()
        let suite = "shoubian.ax.fixture." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let database = folder.appendingPathComponent("history.sqlite")
        let repository = ClipRepository(url: database)
        try repository.record("合成记录", source: "夹具", now: Date(), days: 7, limit: 20)
        let controller = ClipboardController(defaults: defaults, pasteboard: board, database: database)
        defer {
            controller.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? Data().write(to: folder.appendingPathComponent("exit"))
            board.releaseGlobally()
        }
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = [folder.path, board.name.rawValue]
        config.activates = true
        config.createsNewApplicationInstance = true
        let app = try await NSWorkspace.shared.openApplication(at: bundle, configuration: config)
        let stateURL = folder.appendingPathComponent("state.json")
        func fixtureState() throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: stateURL)) as? [String: Any])
        }
        func fixtureText() throws -> String {
            try XCTUnwrap(fixtureState()["text"] as? String)
        }
        func editorHasFocus() -> Bool {
            guard app.isActive, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  let state = try? fixtureState(), state["key"] as? Bool == true,
                  state["firstResponder"] as? Bool == true else { return false }
            return ClipAX.focus(pid: app.processIdentifier).flatMap(ClipAX.selection) != nil
        }
        func waitForEditorFocus() async -> Bool {
            let deadline = ContinuousClock.now + .seconds(2)
            while !editorHasFocus(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(35)) }
            return editorHasFocus()
        }
        func focusFixture() async {
            if editorHasFocus() { return }
            NSApp.yieldActivation(to: app)
            _ = app.activate(options: [.activateAllWindows])
            let request = folder.appendingPathComponent("focus-editor")
            try? Data().write(to: request, options: .atomic)
            let deadline = ContinuousClock.now + .seconds(2)
            while FileManager.default.fileExists(atPath: request.path), ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(30))
            }
            _ = await waitForEditorFocus()
        }
        try await Task.sleep(nanoseconds: 750_000_000)
        let end = Date().addingTimeInterval(5)
        var snapshot: ClipInvocation?
        var actual = CGRect.zero
        var pointer = CGPoint.zero
        while Date() < end {
            let stateURL = folder.appendingPathComponent("state.json")
            if let bytes = try? Data(contentsOf: stateURL), let s = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
               s["pid"] as? Int32 == app.processIdentifier, s["firstResponder"] as? Bool == true, s["text"] as? String == "会议链接：",
               let c = s["caret"] as? [CGFloat], c.count == 4, c[3] > 5 {
                actual = CGRect(x: c[0], y: c[1], width: c[2], height: c[3])
                pointer = NSEvent.mouseLocation
                // Query only our known test process, even if the user switched apps during the test.
                snapshot = ClipInvocation.capture(app: app, pointer: pointer, screens: ClipScreen.connected)
                if snapshot?.anchor.atCaret == true { break }
            }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        let captured = try XCTUnwrap(snapshot)
        var raw = CGRect.zero
        if let e = captured.element, let r = captured.range {
            var neighbor = CFRange(location: max(0, r.location - 1), length: 1)
            let p = AXValueCreate(.cfRange, &neighbor)!
            var data: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(e, kAXBoundsForRangeParameterizedAttribute as CFString, p, &data) == .success, let data {
                _ = AXValueGetValue(data as! AXValue, .cgRect, &raw)
            }
        }
        let state = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("state.json"))) as? [String: Any]
        print("Synthetic fixture geometry: line=\(state?["textLine"] ?? "") window=\(state?["window"] ?? "") firstRect=\(actual) AXcaret=\(captured.anchor.rect) neighborAppKit=\(captured.anchor.screen.appKitRect(raw))")
        XCTAssertGreaterThan(hypot(actual.midX - pointer.x, actual.midY - pointer.y), 100)
        XCTAssertTrue(captured.anchor.atCaret)
        XCTAssertEqual(captured.anchor.rect.minX, actual.minX, accuracy: 4)
        XCTAssertEqual(captured.anchor.rect.midY, actual.midY, accuracy: 6)
        guard captured.anchor.atCaret else { return }
        controller.show(invocation: captured)
        let panel = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title == "快捷剪贴板" })
        let expected = captured.anchor.panelFrame(height: panel.frame.height)
        XCTAssertEqual(panel.frame.minX, expected.minX, accuracy: 1)
        XCTAssertEqual(panel.frame.minY, expected.minY, accuracy: 1)
        XCTAssertTrue(captured.anchor.screen.visible.contains(panel.frame))
        XCTAssertFalse(panel.frame.contains(pointer))
        let editorScreen = NSRectFromString(try XCTUnwrap(state?["screen"] as? String))
        let panelScreen = try XCTUnwrap(panel.screen?.frame)
        let pointerScreen = try XCTUnwrap(NSScreen.screens.first(where: { $0.frame.contains(pointer) })?.frame)
        XCTAssertEqual(captured.anchor.screen.frame, editorScreen)
        XCTAssertEqual(panelScreen, editorScreen)
        if NSScreen.screens.count > 1 { XCTAssertNotEqual(panelScreen, pointerScreen) }
        XCTAssertGreaterThanOrEqual(panel.frame.minY, actual.maxY)
        XCTAssertEqual(panel.frame.maxX, captured.anchor.screen.visible.maxX - 4, accuracy: 1)
        let observedPanel = panel.frame
        print("Clipboard synthetic real AX. editorActive=\(app.isActive) screen=\(NSStringFromRect(captured.anchor.screen.frame)) caret=\(NSStringFromRect(actual)) distance=\(hypot(actual.midX - pointer.x, actual.midY - pointer.y)) panel=\(NSStringFromRect(panel.frame))")
        controller.dismiss(returnFocus: false)
        await focusFixture()
        var delivery = "target unavailable"
        var deliveryTrace = [[String:Any]]()
        let beforeCaretPastes = try XCTUnwrap(fixtureState()["pasteActions"] as? Int)
        if captured.validPasteTarget(), CGPreflightPostEventAccess(), app.isActive {
            controller.setPreference(true, key: ClipPref.paste)
            controller.show(invocation: captured)
            let chosen = try XCTUnwrap(repository.items(snippets: false).first)
            func pressReturn(in panel: NSWindow) throws {
                let popup = try XCTUnwrap(panel.delegate as? ClipPopup)
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
                XCTAssertTrue(popup.handle(event))
            }
            let caretPanel = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title == "快捷剪贴板" })
            try pressReturn(in: caretPanel)
            let expectedText = "会议链接：" + chosen.text
            let started = ProcessInfo.processInfo.systemUptime
            let end = Date().addingTimeInterval(2)
            var arrived = false
            while Date() < end {
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                deliveryTrace.append(["ms":Int((ProcessInfo.processInfo.systemUptime-started)*1000),
                                      "focus":front == app.processIdentifier ? "editor" : (front == ProcessInfo.processInfo.processIdentifier ? "host" : "other"),
                                      "targetValidated":captured.validPasteTarget()])
                let u = folder.appendingPathComponent("state.json")
                if let b = try? Data(contentsOf: u), let s = try JSONSerialization.jsonObject(with: b) as? [String: Any], s["text"] as? String == expectedText {
                    arrived = true
                    break
                }
                try await Task.sleep(nanoseconds: 40_000_000)
            }
            XCTAssertEqual(board.string(forType: .string), chosen.text)
            XCTAssertTrue(arrived, "已验证的合成目标没有收到按 PID 投递的粘贴命令")
            delivery = arrived ? "synthetic external editor received exact private pasteboard text" : "copy verified; directed paste did not arrive"
        }
        print("Clipboard targeted paste: \(delivery)")
        // Re-capture the changed insertion point and accept from the edge panel using Return.
        let caretReturnedFocus = await waitForEditorFocus()
        XCTAssertTrue(caretReturnedFocus, "输入位置面板关闭后，焦点应回到原编辑器")
        let originalText = try fixtureText()
        let beforeShelfPastes = try XCTUnwrap(fixtureState()["pasteActions"] as? Int)
        XCTAssertEqual(beforeShelfPastes - beforeCaretPastes, 1)
        let originalFocus = try XCTUnwrap(ClipAX.focus(pid: app.processIdentifier))
        let selection = try XCTUnwrap(ClipAX.selection(originalFocus))
        let selectedRange = NSRange(location: selection.location, length: selection.length)
        let shelfItem = try XCTUnwrap(repository.items(snippets: false).first)
        let expectedShelfText = (originalText as NSString).replacingCharacters(in: selectedRange, with: shelfItem.text)
        controller.setPreference(true, key: ClipPref.paste)
        controller.setPresentation(.shelf, edge: .bottom)
        controller.show()
        let shelfDeadline = ContinuousClock.now + .seconds(3)
        func currentShelf() -> NSWindow? {
            NSApp.windows.first { $0.isKeyWindow && $0.title == "快捷剪贴板" && $0.firstResponder is ClipShelfHost }
        }
        while currentShelf() == nil && ContinuousClock.now < shelfDeadline { try await Task.sleep(for: .milliseconds(15)) }
        let shelfPanel = try XCTUnwrap(currentShelf())
        XCTAssertEqual(shelfPanel.frame, ClipPanelEdge.bottom.frame(in: captured.anchor.screen.visible))
        XCTAssertTrue(controller.canOfferPaste)
        let shelfPopup = try XCTUnwrap(shelfPanel.delegate as? ClipPopup)
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: shelfPanel.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertTrue(shelfPopup.handle(enter))
        let pasteDeadline = ContinuousClock.now + .seconds(2)
        while try fixtureText() != expectedShelfText, ContinuousClock.now < pasteDeadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        let shelfPasteDelivered = try fixtureText() == expectedShelfText
        XCTAssertTrue(shelfPasteDelivered, "从卡片按回车后，原编辑器应收到完整文字")
        let afterShelfPastes = try XCTUnwrap(fixtureState()["pasteActions"] as? Int)
        XCTAssertEqual(afterShelfPastes, beforeShelfPastes + 1)
        let shelfReturnedFocus = await waitForEditorFocus()
        XCTAssertTrue(shelfReturnedFocus, "卡片回车粘贴后，焦点应回到原编辑器")
        let copyTarget = try XCTUnwrap(ClipInvocation.capture(app: app, pointer: NSEvent.mouseLocation, screens: ClipScreen.connected))
        XCTAssertTrue(copyTarget.canTargetPaste)
        board.clearContents()
        controller.show(invocation: copyTarget)
        let copyPanel = try XCTUnwrap(currentShelf())
        let copyPopup = try XCTUnwrap(copyPanel.delegate as? ClipPopup)
        let copyKey = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: copyPanel.windowNumber, context: nil, characters: "c",
            charactersIgnoringModifiers: "c", isARepeat: false, keyCode: UInt16(kVK_ANSI_C)))
        XCTAssertTrue(copyPopup.handle(copyKey))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(board.string(forType: .string), shelfItem.text)
        XCTAssertEqual(try fixtureText(), expectedShelfText)
        let afterExplicitCopy = try XCTUnwrap(fixtureState()["pasteActions"] as? Int)
        XCTAssertEqual(afterExplicitCopy, afterShelfPastes)
        let copyReturnedFocus = await waitForEditorFocus()
        XCTAssertTrue(copyReturnedFocus, "只复制后，焦点应回到原编辑器")
        controller.setPresentation(.caret)
        let hotkeys = Shortcuts(defaults: defaults)
        var calls = 0
        hotkeys.invoke = { action in
            guard action == .clipboard else { return }
            calls += 1
            if app.isActive { controller.show() } else { controller.show(invocation: captured) }
        }
        defer { hotkeys.shutdown() }
        let configured = KeyChord(code: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey), label: "V")
        let spare = KeyChord(code: UInt32(kVK_F19), modifiers: UInt32(controlKey | optionKey | shiftKey), label: "F19")
        let actualChord: KeyChord? = hotkeys.set(.clipboard, configured, persist: false) ? configured :
            (hotkeys.set(.clipboard, spare, persist: false) ? spare : nil)
        controller.dismiss(returnFocus: true)
        await focusFixture()
        var postedRegisteredChord = false
        var systemOpenedPanel = false
        var systemChordCallbacks = 0
        var systemChordPanelVisible = false
        if ProcessInfo.processInfo.environment["SHOUBIAN_CLIPBOARD_TEST_REGISTERED_CHORD"] == "1",
           actualChord?.sameBinding(configured) == true, hotkeys.isRegistered(.clipboard),
           app.isActive, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
           CGPreflightPostEventAccess() {
            let before = calls
            let both: CGEventFlags = [.maskControl,.maskAlternate]
            let chord: [(Int,Bool,CGEventFlags)] = [
                (kVK_Control,true,.maskControl), (kVK_Option,true,both),
                (kVK_ANSI_V,true,both), (kVK_ANSI_V,false,both),
                (kVK_Option,false,.maskControl), (kVK_Control,false,[])
            ]
            let events = try chord.map { code, down, flags in
                let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down))
                event.flags = flags
                return event
            }
            for (index,event) in events.enumerated() {
                if index != 2 && index != 3 { event.type = .flagsChanged }
                event.post(tap: .cghidEventTap)
                try await Task.sleep(for: .milliseconds(15))
            }
            postedRegisteredChord = true
            // XCTest owns the main run loop. A regular LSUIElement app pumps
            // AppKit events too, which services globally registered Carbon keys.
            for _ in 0..<20 where calls == before {
                while let event = NSApp.nextEvent(matching:.any, until:Date(), inMode:.default, dequeue:true) {
                    NSApp.sendEvent(event)
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            for _ in 0..<100 where !NSApp.windows.contains(where: { $0.title == "快捷剪贴板" && $0.isKeyWindow }) {
                try await Task.sleep(for: .milliseconds(5))
            }
            systemChordCallbacks = calls - before
            systemChordPanelVisible = NSApp.windows.contains { $0.title == "快捷剪贴板" && $0.isVisible }
            systemOpenedPanel = calls == before + 1 && NSApp.windows.contains { $0.title == "快捷剪贴板" && $0.isVisible && $0.isKeyWindow }
            XCTAssertTrue(systemOpenedPanel, "已独占注册的 ⌃⌥V 没有从系统键盘事件打开面板")
            controller.dismiss(returnFocus: true)
        }
        // Exercise the production Carbon handler separately from key delivery.
        var event: EventRef?
        XCTAssertEqual(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event), noErr)
        let press = try XCTUnwrap(event)
        defer { ReleaseEvent(press) }
        var id = EventHotKeyID(signature: 0x53424b59, id: UInt32(ToolAction.allCases.firstIndex(of: .clipboard)! + 1))
        XCTAssertEqual(SetEventParameter(press, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            MemoryLayout<EventHotKeyID>.size, &id), noErr)
        let beforeEvent = calls
        XCTAssertEqual(SendEventToEventTarget(press, GetApplicationEventTarget()), noErr)
        XCTAssertEqual(calls, beforeEvent + 1)
        for _ in 0..<100 where !NSApp.windows.contains(where: { $0.title == "快捷剪贴板" && $0.isKeyWindow }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(NSApp.windows.contains { $0.title == "快捷剪贴板" && $0.isVisible })
        controller.dismiss(returnFocus: true)
        hotkeys.shutdown()
        await focusFixture()
        let endSamples = Date().addingTimeInterval(18)
        var times: [Double] = []
        while times.count < 30, Date() < endSamples {
            // Do not query or interact with an unrelated foreground application.
            guard app.isActive, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                    NSApp.yieldActivation(to: app)
                    _ = app.activate(options: [])
                } else if times.isEmpty {
                    await focusFixture()
                }
                try await Task.sleep(nanoseconds: 60_000_000)
                continue
            }
            let start = ProcessInfo.processInfo.systemUptime
            controller.show()
            for _ in 0..<100 where !NSApp.windows.contains(where: { $0.title == "快捷剪贴板" && $0.isKeyWindow }) {
                try await Task.sleep(for: .milliseconds(5))
            }
            guard let shown = NSApp.windows.first(where: { $0.isVisible && $0.title == "快捷剪贴板" }),
                  shown.isKeyWindow, shown.firstResponder is NSTableView else { controller.dismiss(returnFocus: false); continue }
            shown.contentView?.layoutSubtreeIfNeeded()
            shown.displayIfNeeded()
            CATransaction.flush()
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            controller.dismiss(returnFocus: true)
            await Task.yield()
        }
        let sorted = times.sorted()
        func percentile(_ fraction: Double) -> Double {
            sorted.isEmpty ? 0 : sorted[max(0, Int(ceil(Double(sorted.count) * fraction)) - 1)]
        }
        print("Clipboard warm show(): n=\(times.count) p50=\(percentile(0.5)) ms p95=\(percentile(0.95)) ms")
        XCTAssertEqual(times.count, 30, "有其他应用获取前台，未完成 30 次独占样本")
        try Data().write(to: folder.appendingPathComponent("readonly"))
        let readOnlyDeadline = Date().addingTimeInterval(2)
        var readOnly: ClipInvocation?
        while Date() < readOnlyDeadline {
            if let bytes = try? Data(contentsOf: folder.appendingPathComponent("state.json")),
               let s = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
               s["editable"] as? Bool == false, s["firstResponder"] as? Bool == true {
                readOnly = ClipInvocation.capture(app: app, pointer: NSEvent.mouseLocation, screens: ClipScreen.connected)
                if readOnly?.range?.length == 2 { break }
            }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        let readOnlyTrigger = try XCTUnwrap(readOnly)
        let editorState = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("state.json"))) as? [String:Any] ?? [:]
        XCTAssertEqual(readOnlyTrigger.range?.length, 2)
        XCTAssertFalse(readOnlyTrigger.canTargetPaste)
        controller.setPreference(true, key: ClipPref.paste)
        controller.show(invocation: readOnlyTrigger)
        XCTAssertFalse(controller.canOfferPaste)
        XCTAssertFalse(readOnlyTrigger.validPasteTarget())
        controller.dismiss(returnFocus: true)
        try Data().write(to: folder.appendingPathComponent("exit"))
        let closeDeadline = Date().addingTimeInterval(3)
        while !app.isTerminated && Date() < closeDeadline { try await Task.sleep(nanoseconds: 40_000_000) }
        XCTAssertTrue(app.isTerminated)
        controller.show(invocation: captured)
        let chosen = try XCTUnwrap(repository.items(snippets: false).first)
        controller.accept(chosen)
        try await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertEqual(board.string(forType: .string), chosen.text)
        XCTAssertFalse(captured.validPasteTarget())
        if let out = ProcessInfo.processInfo.environment["SHOUBIAN_CLIPBOARD_TEST_EVIDENCE"] {
            let report: [String: Any] = ["scope": "SwiftPM XCTest and a dedicated external NSTextView; private pasteboard",
                "axTrusted": AXIsProcessTrusted(), "eventPostingAllowed": CGPreflightPostEventAccess(),
                "systemHotkeyInjected": postedRegisteredChord, "systemChordOpenedPanel": systemOpenedPanel,
                "systemChordCallbacks":systemChordCallbacks,"systemChordPanelVisible":systemChordPanelVisible,
                "editorCommandVCount":editorState["cmdVEvents"] ?? -1, "editorPasteCalls":editorState["pasteActions"] ?? -1,
                "editorControlOptionVCount":editorState["ctrlOptVEvents"] ?? -1,
                "registeredShortcut": actualChord?.display ?? "unavailable",
                "caretPasteCountDelta": beforeShelfPastes - beforeCaretPastes,
                "copyOnlyPasteCountDelta": afterExplicitCopy - afterShelfPastes,
                "caretReturnedEditorFocus": caretReturnedFocus, "shelfReturnedEditorFocus": shelfReturnedFocus,
                "copyReturnedEditorFocus": copyReturnedFocus,
                "shelfPasteCountDelta": afterShelfPastes - beforeShelfPastes, "processLocalCarbonEventShowedPanel": calls == beforeEvent + 1,
                "targetedPaste": delivery, "shelfReturnPastedInEditor": shelfPasteDelivered, "deliveryTrace": deliveryTrace, "staleTargetRejected": !captured.validPasteTarget(),
                "readOnlySelectedTextOffersCopy": !readOnlyTrigger.canTargetPaste && readOnlyTrigger.range?.length == 2,
                "textViewFirstRect": NSStringFromRect(actual), "correctedAXRect": NSStringFromRect(captured.anchor.rect),
                "adjacentGlyphAXRect": NSStringFromRect(captured.anchor.screen.appKitRect(raw)), "panelFrame": NSStringFromRect(observedPanel),
                "editorScreenFrame": NSStringFromRect(editorScreen), "panelScreenFrame": NSStringFromRect(panelScreen),
                "pointerScreenFrame": NSStringFromRect(pointerScreen), "pointerPosition": NSStringFromPoint(pointer),
                "pointerAndEditorOnDifferentScreens": pointerScreen != editorScreen, "rightBottomOpensUp": observedPanel.minY >= actual.maxY,
                "panelRightMarginPoints": captured.anchor.screen.visible.maxX - observedPanel.maxX,
                "pointerDistancePoints": hypot(actual.midX - pointer.x, actual.midY - pointer.y),
                "hotShow": ["scope": "production show() with live front app and AX query, until key panel and rendered AppKit transaction",
                    "samplesMs": times, "p50Ms": percentile(0.5), "p95Ms": percentile(0.95)] as [String: Any]]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: out), options: .atomic)
        }
    }
}
