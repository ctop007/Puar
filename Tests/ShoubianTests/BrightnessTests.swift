import AppKit
import XCTest
@testable import Shoubian

final class BrightnessTests: XCTestCase {
    @MainActor func testMenuAndWorkspaceExposeAttachedDisplays() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let app = AppDelegate()
        let menu = MenuPanel()
        defer {
            app.brightness.stop()
            menu.close(restore: false)
            app.workspaceWindow?.close()
            app.shortcuts.shutdown()
        }
        let frame = screen.visibleFrame
        let panel = menu.prepare(app: app, desk: app.organizer,
                                 anchor: CGRect(x: frame.midX, y: frame.maxY, width: 1, height: 1), area: frame)
        XCTAssertNil(menu.editing)
        let content = try XCTUnwrap(panel.contentView)
        for _ in 0..<150 {
            content.layoutSubtreeIfNeeded()
            if !app.brightness.rows.isEmpty && app.brightness.rows.allSatisfy({ $0.mode != .loading }) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(app.brightness.rows.map(\.id), NSScreen.screens.compactMap(\.captureDisplayID))
        XCTAssertTrue(app.brightness.rows.allSatisfy { $0.mode != .loading })
        if let path = ProcessInfo.processInfo.environment["SHOUBIAN_BRIGHTNESS_PREVIEW"] {
            menu.resizeToContent()
            try await Task.sleep(for: .milliseconds(150))
            content.displayIfNeeded()
            let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
        }
        XCTAssertNil(menu.editing)
        app.invoke(.brightness)
        XCTAssertEqual(app.workspacePage, .brightness)
        XCTAssertEqual(app.workspaceWindow?.title, ToolAction.brightness.title)
    }

    func testBrightnessReplyUsesMonitorMaximumAndValidatesAddressAndChecksum() {
        func reply(code: UInt8 = 0x10, result: UInt8 = 0, max: UInt16 = 500, current: UInt16 = 120) -> [UInt8] {
            let bytes: [UInt8] = [0x6e, 0x88, 2, result, code, 0, UInt8(max >> 8), UInt8(truncatingIfNeeded: max),
                                  UInt8(current >> 8), UInt8(truncatingIfNeeded: current)]
            return bytes + [bytes.reduce(0x50, ^)]
        }
        XCTAssertEqual(DDCBrightness.parse(reply())?.maximum, 500)
        XCTAssertEqual(DDCBrightness.parse(reply())?.current, 120)
        XCTAssertEqual(DDCBrightness.parse(reply(current: 0))?.current, 0)
        XCTAssertNil(DDCBrightness.parse(reply(code: 0x12)))
        XCTAssertNil(DDCBrightness.parse(reply(result: 1)))
        XCTAssertNil(DDCBrightness.parse(reply(max: 0, current: 0)))
        XCTAssertNil(DDCBrightness.parse(reply(max: 100)))
        XCTAssertNil(DDCBrightness.parse(Array(reply().dropLast())))
        var corrupted = reply()
        corrupted[9] ^= 1
        XCTAssertNil(DDCBrightness.parse(corrupted))
    }

    @MainActor func testTwoSlidersWriteIndependentlyAndKeepLatestDragValue() async throws {
        let first = BrightnessRow(id: 101, uuid: nil, name: "同型号（1）")
        let second = BrightnessRow(id: 102, uuid: nil, name: "同型号（2）")
        let firstWrites = expectation(description: "先写入首个值，再写入拖动终点")
        firstWrites.expectedFulfillmentCount = 2
        first.configure((.init { value in
            XCTAssertTrue([0.2, 0.4].contains(value))
            firstWrites.fulfill()
            return value
        }, 0.1))
        let secondWrite = expectation(description: "只写入第二块屏一次")
        second.configure((.init { value in
            XCTAssertEqual(value, 0.8)
            secondWrite.fulfill()
            return value
        }, 0.7))
        first.set(0.2)
        first.set(0.3)
        first.set(0.4)
        XCTAssertEqual(second.value, 0.7)
        second.set(0.8)
        await fulfillment(of: [firstWrites, secondWrite], timeout: 3)
        XCTAssertEqual(first.value, 0.4)
        XCTAssertEqual(second.value, 0.8)
    }

    @MainActor func testFailedWriteRestoresConfirmedValueAndDisconnectedRowIgnoresWrites() async throws {
        let row = BrightnessRow(id: 201, uuid: nil, name: "显示器", allowsSoftwareDimming: false)
        row.configure((.init { _ in nil }, 0.65))
        row.set(0.4)
        for _ in 0..<100 where !row.failed { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(row.failed)
        XCTAssertEqual(row.value, 0.65)
        row.disconnect()
        row.set(0.1)
        XCTAssertEqual(row.mode, .unavailable)
        XCTAssertEqual(row.value, 0.65)
    }

    @MainActor func testExternalControlsHardwareAndBlackoutRequiresExplicitZero() async {
        let row = BrightnessRow(id: 305, uuid: nil, name: "外接屏", isExternal: true) { _ in
            CGRect(x: -110_000, y: -110_000, width: 40, height: 40)
        }
        row.configure((.init { $0 }, 0.53))
        XCTAssertEqual(row.value, 0.53)
        for target in [0.5, 0.1, 0, 1] {
            row.set(target)
            await drainHardwareWrites()
            XCTAssertEqual(row.value, target)
            XCTAssertFalse(row.failed)
            XCTAssertEqual(row.isBlackedOut, target == 0)
        }
        row.configure((.init { $0 }, 0))
        XCTAssertFalse(row.isBlackedOut)
        row.set(0)
        await drainHardwareWrites()
        XCTAssertTrue(row.isBlackedOut)
        row.restoreFromBlackout()
        await drainHardwareWrites()
        XCTAssertGreaterThan(row.value, 0)
        XCTAssertFalse(row.usesSoftwareShade)
    }

    @MainActor func testIgnoredMinimumWriteDoesNotHideFailureBehindShade() async {
        let row = BrightnessRow(id: 306, uuid: nil, name: "外接屏", isExternal: true)
        row.configure((.init { _ in 0.53 }, 0.53))
        row.setExtendedRange(true)
        row.set(0.1)
        await drainHardwareWrites()
        XCTAssertFalse(row.usesSoftwareShade)
        XCTAssertTrue(row.failed)
        XCTAssertEqual(row.retryValue, 0.1)
        row.setExtendedRange(false)
        XCTAssertEqual(row.value, 0.53)
    }

    @MainActor func testExternalDisplayContinuesDimmingBelowItsHardwareMinimum() async throws {
        _ = NSApplication.shared
        let frame = CGRect(x: -100_000, y: -100_000, width: 40, height: 40)
        let row = BrightnessRow(id: 301, uuid: nil, name: "外接屏", isExternal: true) { _ in frame }
        defer { row.disconnect() }

        let minimumWrite = expectation(description: "软件调暗期间只写入一次背光下限")
        let control = BrightnessHardware.Control { fraction in
            if fraction == 0 {
                minimumWrite.fulfill()
                return 0
            }
            XCTAssertEqual(fraction, 1)
            return fraction
        }
        row.configure((control, 0.5))
        row.setExtendedRange(true)
        XCTAssertEqual(row.value, 0.6, accuracy: 0.0001)
        row.set(0.2)
        await drainHardwareWrites()
        XCTAssertEqual(row.value, 0.2)
        XCTAssertFalse(row.failed)

        row.set(0.1)
        let shade = try XCTUnwrap(NSApp.windows.first { $0.frame == frame })
        XCTAssertEqual(shade.alphaValue, 0.5, accuracy: 0.0001)
        XCTAssertLessThan(shade.level.rawValue, NSWindow.Level.popUpMenu.rawValue)
        row.set(0)
        await drainHardwareWrites()
        await fulfillment(of: [minimumWrite], timeout: 1)
        XCTAssertEqual(shade.alphaValue, 1, accuracy: 0.0001)
        XCTAssertEqual(row.value, 0)
        XCTAssertFalse(row.failed)

        row.configure((control, 0))
        XCTAssertEqual(row.value, 0)
        XCTAssertTrue(shade.isVisible)
        row.set(1)
        await drainHardwareWrites()
        XCTAssertEqual(row.value, 1)
        XCTAssertFalse(shade.isVisible)
    }

    @MainActor func testSoftwareOnlyDisplayReachesZeroAndClearsShadeOnDisconnect() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: -100_000, y: -100_000, width: 40, height: 40)
        let row = BrightnessRow(id: 302, uuid: nil, name: "软件调暗") { _ in frame }
        defer { row.disconnect() }
        row.configure(nil)
        XCTAssertEqual(row.adjustmentRange, 0...1)
        row.set(0)

        let shade = try XCTUnwrap(NSApp.windows.first { $0.frame == frame })
        XCTAssertEqual(shade.alphaValue, 1, accuracy: 0.0001)
        row.configure(nil)
        XCTAssertEqual(row.value, 0)
        XCTAssertTrue(shade.isVisible)
        row.disconnect()
        XCTAssertFalse(shade.isVisible)
    }

    @MainActor func testUnconfirmedMinimumStillBlacksOutAndRetryAffectsOnlyThatDisplay() async throws {
        _ = NSApplication.shared
        let frame = CGRect(x: -104_000, y: -104_000, width: 42, height: 42)
        let first = BrightnessRow(id: 401, uuid: nil, name: "外接屏", isExternal: true) { _ in frame }
        let second = BrightnessRow(id: 402, uuid: nil, name: "内建屏")
        let model = DisplayBrightness(rows: [first, second])
        defer { model.stop() }
        let ready = DispatchSemaphore(value: 0)
        first.configure((.init { target in
            XCTAssertEqual(target, 0)
            return ready.wait(timeout: .now()) == .success ? 0 : .nan
        }, 0.5))
        first.setExtendedRange(true)
        second.configure((.init { $0 }, 0.42))
        model.set(0, for: first)
        XCTAssertFalse(first.usesSoftwareShade)
        await drainHardwareWrites()
        XCTAssertTrue(first.isBlackedOut)
        XCTAssertEqual(first.value, 0)
        XCTAssertTrue(first.failed)
        XCTAssertEqual(first.retryValue, 0)
        model.syncEnabled = true
        ready.signal()
        first.retry()
        await drainHardwareWrites()
        XCTAssertTrue(first.usesSoftwareShade)
        XCTAssertFalse(first.failed)
        XCTAssertNil(first.retryValue)
        XCTAssertEqual(first.value, 0)
        XCTAssertEqual(second.value, 0.42)
        XCTAssertEqual(second.revision, 0)
    }

    @MainActor func testUnavailableSoftwareDisplayFailsVisiblyAndRetainsLastConfirmedValue() {
        let row = BrightnessRow(id: 403, uuid: nil, name: "镜像切换中") { _ in nil }
        row.configure(nil)
        row.set(0.2)
        XCTAssertTrue(row.failed)
        XCTAssertEqual(row.value, 1)
        XCTAssertEqual(row.retryValue, 0.2)
        row.set(1)
        XCTAssertFalse(row.failed)
        XCTAssertNil(row.retryValue)
        row.set(0.45)
        row.disconnect()
        row.retry()
        XCTAssertFalse(row.failed)
        XCTAssertEqual(row.mode, .unavailable)
    }

    @MainActor func testObsoleteSliderCallbackCannotChangeNewlyConnectedDisplays() {
        let old = BrightnessRow(id: 404, uuid: "A", name: "旧屏幕")
        let current = BrightnessRow(id: 404, uuid: "B", name: "新屏幕")
        old.configure((.init { $0 }, 0.3))
        current.configure((.init { $0 }, 0.6))
        let model = DisplayBrightness(rows: [current])
        defer { model.stop() }
        model.syncEnabled = true
        model.set(0.5, for: old)
        XCTAssertEqual(current.value, 0.6)
        XCTAssertEqual(current.revision, 0)
    }

    @MainActor private func drainHardwareWrites() async {
        await withCheckedContinuation { done in
            BrightnessHardware.queue.async { DispatchQueue.main.async { done.resume() } }
        }
    }
}
