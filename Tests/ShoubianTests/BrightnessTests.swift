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

    @MainActor func testExternalDisplayDefaultsToCombinedHardwareAndLUTDimming() async {
        final class WriteRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [Double] = []
            func append(_ value: Double) { lock.lock(); defer { lock.unlock() }; values.append(value) }
            var snapshot: [Double] { lock.lock(); defer { lock.unlock() }; return values }
        }
        var appliedGains: [Double] = []
        var restoreCount = 0
        let hardwareWrites = WriteRecorder()
        let row = BrightnessRow(
            id: 305,
            uuid: nil,
            name: "外接屏",
            isExternal: true,
            colorTable: { _, gain in
                appliedGains.append(gain)
                return true
            },
            restoreColorTable: { _ in
                restoreCount += 1
            },
            softwareFrame: { _ in CGRect(x: -110_000, y: -110_000, width: 40, height: 40) }
        )
        let control = BrightnessHardware.Control { target in
            hardwareWrites.append(target)
            return target
        }
        XCTAssertTrue(row.extendsHardwareRange)
        row.configure((control, 1.0))
        XCTAssertEqual(row.value, 1.0, accuracy: 0.0001)

        // 上半段 1.0 -> 0.5 仅调整硬件背光，不修改显卡 LUT。
        row.set(0.75)
        await drainHardwareWrites()
        XCTAssertEqual(row.value, 0.75, accuracy: 0.0001)
        XCTAssertEqual(hardwareWrites.snapshot.last ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertTrue(appliedGains.isEmpty)
        XCTAssertFalse(row.usesColorTableDimming)
        XCTAssertFalse(row.usesSoftwareShade)

        // 达到切换点 0.5 时物理背光归零，仍不压暗显卡 LUT。
        row.set(0.5)
        await drainHardwareWrites()
        XCTAssertEqual(hardwareWrites.snapshot.last ?? -1, 0.0, accuracy: 0.0001)
        XCTAssertEqual(row.value, 0.5, accuracy: 0.0001)
        XCTAssertFalse(row.usesColorTableDimming)
        XCTAssertFalse(row.usesSoftwareShade)

        // 下半段 0.5 -> 0.0 保持物理背光 0，平滑将显卡硬件 LUT 增益压至 0.0，绝不创建假黑窗。
        let writeCountAtCutoff = hardwareWrites.snapshot.count
        row.set(0.25)
        XCTAssertEqual(row.value, 0.25, accuracy: 0.0001)
        XCTAssertEqual(appliedGains.last ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertTrue(row.usesColorTableDimming)
        XCTAssertFalse(row.usesSoftwareShade)
        XCTAssertEqual(hardwareWrites.snapshot.count, writeCountAtCutoff)

        row.set(0)
        XCTAssertEqual(row.value, 0, accuracy: 0.0001)
        XCTAssertEqual(appliedGains.last ?? -1, 0, accuracy: 0.0001)
        XCTAssertTrue(row.usesColorTableDimming)
        XCTAssertFalse(row.usesSoftwareShade)

        // 拉回上半段自动恢复基准 LUT。
        row.set(0.8)
        await drainHardwareWrites()
        XCTAssertEqual(row.value, 0.8, accuracy: 0.0001)
        XCTAssertEqual(hardwareWrites.snapshot.last ?? -1, 0.6, accuracy: 0.0001)
        XCTAssertFalse(row.usesColorTableDimming)
        XCTAssertGreaterThanOrEqual(restoreCount, 1)

        // 断开连接时也必须恢复已修改的 LUT。
        let restoresBeforeDisconnect = restoreCount
        row.set(0.1)
        await drainHardwareWrites()
        XCTAssertTrue(row.usesColorTableDimming)
        row.disconnect()
        XCTAssertFalse(row.usesColorTableDimming)
        XCTAssertEqual(restoreCount, restoresBeforeDisconnect + 1)
    }

    @MainActor func testHardwareOnlyModeMapsDirectlyWithoutLUTOrShade() async {
        final class WriteRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [Double] = []
            func append(_ value: Double) { lock.lock(); defer { lock.unlock() }; values.append(value) }
            var snapshot: [Double] { lock.lock(); defer { lock.unlock() }; return values }
        }
        var appliedGains: [Double] = []
        var restoreCount = 0
        let hardwareWrites = WriteRecorder()
        let row = BrightnessRow(
            id: 307,
            uuid: nil,
            name: "外接屏",
            isExternal: true,
            colorTable: { _, gain in
                appliedGains.append(gain)
                return true
            },
            restoreColorTable: { _ in
                restoreCount += 1
            },
            softwareFrame: { _ in CGRect(x: -110_000, y: -110_000, width: 40, height: 40) }
        )
        row.configure((.init { target in
            hardwareWrites.append(target)
            return target
        }, 0.6))
        row.setExtendedRange(false)
        XCTAssertFalse(row.extendsHardwareRange)
        XCTAssertEqual(row.value, 0.6, accuracy: 0.0001)

        row.set(0)
        await drainHardwareWrites()
        XCTAssertEqual(hardwareWrites.snapshot.last ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(row.value, 0, accuracy: 0.0001)
        XCTAssertFalse(row.usesColorTableDimming)
        XCTAssertFalse(row.usesSoftwareShade)
        XCTAssertTrue(appliedGains.isEmpty)
        XCTAssertEqual(restoreCount, 0)
    }

    @MainActor func testIgnoredMinimumWriteDoesNotHideFailureBehindLUT() async {
        var appliedGains: [Double] = []
        let row = BrightnessRow(
            id: 306,
            uuid: nil,
            name: "外接屏",
            isExternal: true,
            colorTable: { _, gain in
                appliedGains.append(gain)
                return true
            },
            restoreColorTable: { _ in }
        )
        row.configure((.init { _ in 0.53 }, 0.53))
        row.set(0.1)
        await drainHardwareWrites()
        XCTAssertFalse(row.usesColorTableDimming)
        XCTAssertFalse(row.usesSoftwareShade)
        XCTAssertTrue(appliedGains.isEmpty)
        XCTAssertTrue(row.failed)
        XCTAssertEqual(row.retryValue, 0.1)
        row.setExtendedRange(false)
        XCTAssertEqual(row.value, 0.53)
    }

    @MainActor func testExternalDisplayFallsBackToClickThroughShadeWhenLUTUnsupported() async throws {
        _ = NSApplication.shared
        let frame = CGRect(x: -100_000, y: -100_000, width: 40, height: 40)
        let row = BrightnessRow(
            id: 301,
            uuid: nil,
            name: "投屏显示器",
            isExternal: true,
            colorTable: { _, _ in false },
            restoreColorTable: { _ in },
            softwareFrame: { _ in frame }
        )
        defer { row.disconnect() }

        let minimumWrite = expectation(description: "深暗期间仅写入一次背光下限")
        let control = BrightnessHardware.Control { fraction in
            if fraction == 0 {
                minimumWrite.fulfill()
                return 0
            }
            XCTAssertEqual(fraction, 1)
            return fraction
        }
        row.configure((control, 0.5))
        XCTAssertEqual(row.value, 0.75, accuracy: 0.0001)
        row.set(0.25)
        await drainHardwareWrites()
        XCTAssertEqual(row.value, 0.25)
        XCTAssertFalse(row.failed)

        let shade = try XCTUnwrap(NSApp.windows.first { $0.frame == frame })
        XCTAssertEqual(shade.alphaValue, 0.5, accuracy: 0.0001)
        XCTAssertTrue(shade.ignoresMouseEvents)
        XCTAssertLessThan(shade.level.rawValue, NSWindow.Level.popUpMenu.rawValue)

        row.set(0)
        await drainHardwareWrites()
        await fulfillment(of: [minimumWrite], timeout: 1)
        XCTAssertEqual(shade.alphaValue, 1, accuracy: 0.0001)
        XCTAssertTrue(shade.ignoresMouseEvents)
        XCTAssertFalse(shade.isOpaque)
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
        let row = BrightnessRow(
            id: 302,
            uuid: nil,
            name: "软件调暗",
            colorTable: { _, _ in false },
            restoreColorTable: { _ in },
            softwareFrame: { _ in frame }
        )
        defer { row.disconnect() }
        row.configure(nil)
        XCTAssertEqual(row.adjustmentRange, 0...1)
        row.set(0)

        let shade = try XCTUnwrap(NSApp.windows.first { $0.frame == frame })
        XCTAssertEqual(shade.alphaValue, 1, accuracy: 0.0001)
        XCTAssertTrue(shade.ignoresMouseEvents)
        row.configure(nil)
        XCTAssertEqual(row.value, 0)
        XCTAssertTrue(shade.isVisible)
        row.disconnect()
        XCTAssertFalse(shade.isVisible)
    }

    @MainActor func testUnconfirmedMinimumStillDimsViaLUTAndRetryAffectsOnlyThatDisplay() async throws {
        var appliedGains: [Double] = []
        let first = BrightnessRow(
            id: 401,
            uuid: nil,
            name: "外接屏",
            isExternal: true,
            colorTable: { _, gain in
                appliedGains.append(gain)
                return true
            },
            restoreColorTable: { _ in }
        )
        let second = BrightnessRow(
            id: 402,
            uuid: nil,
            name: "内建屏",
            colorTable: { _, _ in false },
            restoreColorTable: { _ in }
        )
        let model = DisplayBrightness(rows: [first, second])
        defer { model.stop() }
        let ready = DispatchSemaphore(value: 0)
        first.configure((.init { target in
            XCTAssertEqual(target, 0)
            return ready.wait(timeout: .now()) == .success ? 0 : .nan
        }, 0.5))
        second.configure((.init { $0 }, 0.42))
        model.set(0, for: first)
        XCTAssertFalse(first.usesColorTableDimming)
        await drainHardwareWrites()
        XCTAssertTrue(first.usesColorTableDimming)
        XCTAssertEqual(appliedGains.last ?? -1, 0, accuracy: 0.0001)
        XCTAssertFalse(first.usesSoftwareShade)
        XCTAssertEqual(first.value, 0)
        XCTAssertTrue(first.failed)
        XCTAssertEqual(first.retryValue, 0)
        model.syncEnabled = true
        ready.signal()
        first.retry()
        await drainHardwareWrites()
        XCTAssertTrue(first.usesColorTableDimming)
        XCTAssertFalse(first.failed)
        XCTAssertNil(first.retryValue)
        XCTAssertEqual(first.value, 0)
        XCTAssertEqual(second.value, 0.42)
        XCTAssertEqual(second.revision, 0)
    }

    @MainActor func testUnavailableSoftwareDisplayFailsVisiblyAndRetainsLastConfirmedValue() {
        let row = BrightnessRow(
            id: 403,
            uuid: nil,
            name: "镜像切换中",
            colorTable: { _, _ in false },
            restoreColorTable: { _ in },
            softwareFrame: { _ in nil }
        )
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
