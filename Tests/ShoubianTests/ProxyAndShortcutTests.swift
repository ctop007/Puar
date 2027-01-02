import XCTest
import AppKit
import Carbon
@testable import Shoubian

final class ProxyAndShortcutTests: XCTestCase {
    func testOwnedProxyRestoresOnlyFieldsHandedToUs() throws {
        let before: [String:Any] = ["HTTPEnable":1,"HTTPProxy":"older.local","HTTPPort":9001,"ExceptionsList":["*.local"],"ProxyAutoConfigEnable":1]
        let snapshot = RelayJournal(service:"test",current:before,port:18000)
        let read = try RelayJournal(data:snapshot.data())
        var active = before.merging(snapshot.owned) { _, v in v }
        active["ExceptionsList"] = ["new.local"]
        let restored = try read.restored(active)
        var expect = before; expect["ExceptionsList"] = ["new.local"]
        XCTAssertTrue(NSDictionary(dictionary:restored).isEqual(to:expect))
        active["HTTPPort"] = 9002
        XCTAssertThrowsError(try read.restored(active))
        XCTAssertEqual(try read.restored(active,force:true)["HTTPPort"] as? Int,9001)
        XCTAssertEqual(try read.restored(before)["HTTPPort"] as? Int,9001)
    }
    func testYAMLSubscriptionRefreshPreservesOrderAndOnlyValidSnapshots() throws {
        let id = UUID()
        func source(_ names: [String], id: UUID) throws -> RelaySource {
            let rows = names.map { "  - {name: '\($0)', type: socks5, server: 127.0.0.1, port: 18001}" }
            return try RelayImport.parse(Data(("proxies:\n" + rows.joined(separator:"\n")).utf8),source:id,address:nil,name:"测试")
        }
        var library = RelayLibrary()
        let first = try source(["A","B","C"],id:id)
        library.replace(first)
        library.queue = [first.nodes[2].id,first.nodes[0].id]
        library.replace(try source(["A","C","D"],id:id))
        XCTAssertEqual(library.queue,[first.nodes[2].id,first.nodes[0].id])
        let deduplicated = try source(["A","A"],id:id)
        XCTAssertEqual(deduplicated.nodes.map(\.name), ["A", "A (2)"])
        XCTAssertEqual(library.nodes.count,3)
        library.replace(try source(["A"],id:UUID()))
        XCTAssertEqual(Set(library.nodes.map(\.id)).count,4)
        XCTAssertThrowsError(try RelayImport.remote("http://example.invalid/test"))
        XCTAssertThrowsError(try RelayImport.parse(Data("proxies:\n - [".utf8),source:id,address:nil,name:"测试"))
    }
    func testCooldownSkipsFailedNodesThenHonorsRecoveryPolicyAcrossBatches() {
        var health = RelayHealth()
        let queue = (0..<10).map(String.init)
        let now = Date()
        health.record(["0": -1, "1": 80, "9": 30], now: now, freezeSeconds: 120)
        XCTAssertEqual(health.probeOrder(queue: queue, current: "1", returnToPreferred: true, now: now.addingTimeInterval(119)), Array(queue.dropFirst()))
        let recovered = now.addingTimeInterval(120)
        XCTAssertEqual(health.probeOrder(queue: queue, current: "1", returnToPreferred: true, now: recovered), queue)
        XCTAssertEqual(health.probeOrder(queue: queue, current: "9", returnToPreferred: false, now: recovered).first, "9")
        health.record(["0": 12, "9": -1], now: recovered, freezeSeconds: 15)
        XCTAssertEqual(health.probeOrder(queue: queue, current: "9", returnToPreferred: false, now: recovered).first, "0")
        XCTAssertNil(health.frozenUntil["0"])
        XCTAssertEqual(health.frozenUntil["9"], recovered.addingTimeInterval(15))
    }
    @MainActor func testClipboardShortcutDispatchesOnceUntilRelease() {
        _ = NSApplication.shared
        let shortcuts = Shortcuts()
        defer { shortcuts.shutdown() }
        var actions = [ToolAction]()
        shortcuts.invoke = { actions.append($0) }
        shortcuts.handle(.clipboard, isDown: true)
        shortcuts.handle(.clipboard, isDown: true)
        shortcuts.handle(.clipboard, isDown: false)
        shortcuts.handle(.clipboard, isDown: true)
        XCTAssertEqual(actions, [.clipboard, .clipboard])
    }
    func testUniqueDefaultsAndKeyboardLabels() {
        let defaulted = ToolAction.allCases.filter { $0.initial != nil }
        XCTAssertEqual(Set(defaulted), Set([.capture, .selectionTranslation]))
        let chords = defaulted.compactMap(\.initial)
        XCTAssertEqual(Set(chords.map { "\($0.modifiers)-\($0.code)" }).count, chords.count)
        XCTAssertEqual(ToolAction.capture.initial?.display, "⌃⌥A")
        XCTAssertEqual(ToolAction.selectionTranslation.initial?.display, "⌃⌥S")
        XCTAssertNil(ToolAction.clipboard.initial)
        XCTAssertTrue(KeyChord(code: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | optionKey), label: "a").sameBinding(ToolAction.capture.initial!))
    }
    func testFunctionKeysCanBeRecordedAlone() throws {
        func event(keyCode: UInt16, flags: NSEvent.ModifierFlags = [], chars: String = "") throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                            timestamp: 0, windowNumber: 0, context: nil,
                                            characters: chars, charactersIgnoringModifiers: chars,
                                            isARepeat: false, keyCode: keyCode))
        }
        // 纯 F4 可直接录制
        let f4 = try XCTUnwrap(KeyChord(event: event(keyCode: 118)))
        XCTAssertEqual(f4.code, 118)
        XCTAssertEqual(f4.modifiers, 0)
        XCTAssertEqual(f4.display, "F4")
        // ⇧F4 也支持（shift 计入修饰键）
        let shiftF4 = try XCTUnwrap(KeyChord(event: event(keyCode: 118, flags: .shift)))
        XCTAssertEqual(shiftF4.modifiers, UInt32(shiftKey))
        XCTAssertEqual(shiftF4.display, "⇧F4")
        // 普通字母不加修饰键仍然拒绝，避免裸键占用系统输入
        let letter = try event(keyCode: 0, chars: "a")
        XCTAssertNil(KeyChord(event: letter))
        // 普通字母加 ⌘ 照旧可用
        let cmdA = try XCTUnwrap(KeyChord(event: event(keyCode: 0, flags: .command, chars: "a")))
        XCTAssertEqual(cmdA.display, "⌘A")
    }
}
