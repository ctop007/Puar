import AppKit
import Carbon
import XCTest
@testable import Shoubian

final class WindowManagementTests: XCTestCase {
    func testMagnetKeyboardMap() {
        let labels = ["⌃⌥←", "⌃⌥→", "⌃⌥↑", "⌃⌥↓", "⌃⌥U", "⌃⌥I", "⌃⌥J", "⌃⌥K",
                      "⌃⌥D", "⌃⌥E", "⌃⌥F", "⌃⌥T", "⌃⌥G", "⌃⌥⌘→", "⌃⌥⌘←", "⌃⌥↩", "⌃⌥C", "⌃⌥⌫"]
        let codes = [123, 124, 126, 125, 32, 34, 38, 40, 2, 14, 3, 17, 5, 124, 123, 36, 8, 51]
        XCTAssertEqual(WindowCommand.groups.flatMap { $0 }, WindowCommand.allCases)
        XCTAssertEqual(WindowCommand.allCases.map { $0.chord.display }, labels)
        XCTAssertEqual(WindowCommand.allCases.map { Int($0.chord.code) }, codes)
        XCTAssertNil(ToolAction.regionTranslation.initial)
        XCTAssertTrue(WindowCommand.allCases.allSatisfy { ToolAction.window($0).initial == nil })
    }

    @MainActor func testUserBindingsWinOnUpgrade() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let saved = try XCTUnwrap(ToolAction.selectionTranslation.initial)
        defaults.set(try JSONEncoder().encode(saved), forKey: "key.regionTranslation")
        defaults.set(Data(), forKey: "key.capture")
        let keys = Shortcuts(defaults: defaults)
        defer { keys.shutdown() }
        XCTAssertEqual(keys.chords[.regionTranslation], saved)
        XCTAssertNil(keys.chords[.selectionTranslation])
        XCTAssertNotNil(keys.errors[.selectionTranslation])
        XCTAssertNil(keys.chords[.capture])
    }

    func testTilesCoverOddSizedDisplayWithNegativeOrigin() throws {
        let area = CGRect(x: -1711, y: -311, width: 1711, height: 1079)
        func tile(_ cmd: WindowCommand) throws -> CGRect {
            try XCTUnwrap(cmd.destination(for: area, screens: [area], original: nil))
        }
        let quarters = try [WindowCommand.topLeft, .topRight, .bottomLeft, .bottomRight].map(tile)
        XCTAssertEqual(quarters[0].union(quarters[1]), try tile(.top))
        XCTAssertEqual(quarters[2].union(quarters[3]), try tile(.bottom))
        XCTAssertEqual(quarters[0].union(quarters[2]), try tile(.left))
        XCTAssertEqual(quarters[1].union(quarters[3]), try tile(.right))
        let thirds = try [WindowCommand.leftThird, .middleThird, .rightThird].map(tile)
        XCTAssertEqual(thirds[0].maxX, thirds[1].minX)
        XCTAssertEqual(thirds[1].maxX, thirds[2].minX)
        XCTAssertEqual(thirds[0].union(thirds[1]), try tile(.leftTwoThirds))
        XCTAssertEqual(thirds[1].union(thirds[2]), try tile(.rightTwoThirds))
        XCTAssertEqual(thirds.reduce(CGRect.null) { $0.union($1) }, area)
        XCTAssertEqual(try tile(.maximize), area)
    }

    func testDisplayTransferCenterRestoreAndEdges() throws {
        let a = CGRect(x: -1440, y: -200, width: 1440, height: 900)
        let b = CGRect(x: 0, y: 24, width: 2000, height: 1200)
        let original = CGRect(x: -720, y: -200, width: 720, height: 900)
        let right = try XCTUnwrap(WindowCommand.nextDisplay.destination(for: original, screens: [a, b], original: nil))
        XCTAssertEqual(right, CGRect(x: 1000, y: 24, width: 1000, height: 1200))
        XCTAssertEqual(WindowCommand.previousDisplay.destination(for: right, screens: [a, b], original: nil), original)
        XCTAssertNil(WindowCommand.nextDisplay.destination(for: original, screens: [a], original: nil))
        XCTAssertEqual(WindowCommand.restore.destination(for: right, screens: [a, b], original: original), original)
        let recovered = try XCTUnwrap(WindowCommand.restore.destination(for: right, screens: [b], original: original))
        XCTAssertTrue(b.contains(recovered))
        XCTAssertEqual(WindowCommand.center.destination(for: original, screens: [a], original: nil)?.midX, a.midX)
        XCTAssertEqual(WindowCommand.edge(at: a.origin, in: a), .topLeft)
        XCTAssertEqual(WindowCommand.edge(at: CGPoint(x: a.midX, y: a.minY), in: a), .maximize)
        XCTAssertNil(WindowCommand.edge(at: CGPoint(x: a.midX, y: a.midY), in: a))
    }

    func testTransferRetainsSharedTileEdgesOnOddDisplays() throws {
        let source = CGRect(x: -1500, y: -300, width: 1500, height: 900)
        let destination = CGRect(x: 0, y: 37, width: 1777, height: 913)
        let screens = [source, CGRect.zero, destination]
        func move(_ command: WindowCommand) throws -> CGRect {
            let tile = try XCTUnwrap(command.destination(for: source, screens: screens, original: nil))
            return try XCTUnwrap(WindowCommand.nextDisplay.destination(for: tile, screens: screens, original: nil))
        }
        let left = try move(.left), right = try move(.right)
        XCTAssertEqual(left.maxX, right.minX)
        XCTAssertEqual(left.union(right), destination)
        XCTAssertEqual(try move(.top).maxY, try move(.bottom).minY)
        XCTAssertEqual(try move(.leftThird).maxX, try move(.middleThird).minX)
        XCTAssertEqual(try move(.middleThird).maxX, try move(.rightThird).minX)
        XCTAssertNil(WindowCommand.nextDisplay.destination(for: source, screens: [source, .zero, .infinite], original: nil))
        XCTAssertNil(WindowCommand.center.destination(for: .null, screens: screens, original: nil))
    }

    func testRestoringWithMissingScreenKeepsWindowReachable() throws {
        let left = CGRect(x: -1600, y: 20, width: 1600, height: 900)
        let main = CGRect(x: 0, y: 20, width: 1440, height: 800)
        let current = main.insetBy(dx: 75, dy: 25)
        let original = CGRect(x: -940, y: 68, width: 1000, height: 700)
        XCTAssertEqual(WindowCommand.restore.destination(for: current, screens: [left, main], original: original), original)
        let recovered = try XCTUnwrap(WindowCommand.restore.destination(for: current, screens: [main], original: original))
        XCTAssertTrue(main.contains(recovered))
        XCTAssertEqual(recovered.size, original.size)
        XCTAssertEqual(recovered.minY, original.minY)
        let oversized = CGRect(x: 1550, y: 0, width: 2000, height: 1100)
        XCTAssertEqual(WindowCommand.center.destination(for: oversized, screens: [left, main], original: nil), main)
        XCTAssertEqual(WindowCommand.screenIndex(for: oversized, in: [left, main]), 1)
        XCTAssertEqual(WindowCommand.restore.destination(for: current, screens: [left, main], original: oversized), main)
        XCTAssertNil(WindowCommand.restore.destination(for: current, screens: [main], original: .null))
    }

    @MainActor func testLocalTilingRespectsContentLimitsAndDoesNotRetainClosedWindows() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = WindowManager(defaults: defaults)
        let area = CGRect(x: 0, y: 32, width: 1440, height: 860)
        let initial = CGRect(x: 120, y: 90, width: 960, height: 630)
        let owner = NSWindow(contentRect: WindowCoordinates.flip(initial), styleMask: [.titled, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false
        owner.contentMinSize = CGSize(width: 760, height: 500)
        let window = ManagedWindow.local(owner)
        XCTAssertFalse(ManagedWindow.eligible(owner))
        XCTAssertEqual(manager.execute(.restore, on: window, screens: [area]), .noOriginal)
        XCTAssertEqual(manager.execute(.nextDisplay, on: window, screens: [area]), .oneScreen)
        XCTAssertNil(manager.execute(.bottomRight, on: window, screens: [area]))
        let placed = try XCTUnwrap(window.frame)
        XCTAssertEqual(placed.maxX, area.maxX)
        XCTAssertEqual(placed.maxY, area.maxY)
        XCTAssertEqual(placed.size, owner.contentMinSize)
        XCTAssertTrue(manager.hasHistory(in: .current))
        XCTAssertNil(manager.execute(.middleThird, on: window, screens: [area]))
        XCTAssertEqual(window.frame?.midX, area.midX)
        XCTAssertEqual(window.frame?.width, 760)
        XCTAssertEqual(manager.originals[window], initial)
        XCTAssertNil(manager.execute(.restore, on: window, screens: [area]))
        XCTAssertEqual(window.frame, initial)
        XCTAssertTrue(manager.originals.isEmpty)
        XCTAssertNil(manager.execute(.left, on: window, screens: [area]))
        XCTAssertFalse(manager.originals.isEmpty)
        XCTAssertFalse(owner.isVisible)
        owner.close()
        XCTAssertTrue(manager.originals.isEmpty)
        XCTAssertFalse(manager.hasHistory(in: .current))
    }

    @MainActor func testFixedSizeWindowCanMoveButRejectedResizeDoesNotCreateRestorePoint() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = WindowManager(defaults: defaults)
        let area = CGRect(x: 0, y: 24, width: 1500, height: 900)
        let box = CGRect(x: 90, y: 70, width: 480, height: 320)
        let owner = NSWindow(contentRect: WindowCoordinates.flip(box), styleMask: [.titled, .fullSizeContentView],
                             backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false
        defer { owner.close() }
        let window = ManagedWindow.local(owner)
        XCTAssertEqual(manager.execute(.left, on: window, screens: [area]), .notResizable)
        XCTAssertTrue(manager.originals.isEmpty)
        XCTAssertEqual(window.frame, box)
        XCTAssertNil(manager.execute(.center, on: window, screens: [area]))
        XCTAssertEqual(window.frame?.size, box.size)
        XCTAssertEqual(window.frame?.midX, area.midX)
        XCTAssertNil(manager.execute(.restore, on: window, screens: [area]))
        XCTAssertEqual(window.frame, box)
        let next = CGRect(x: area.maxX, y: -200, width: 1024, height: 768)
        XCTAssertNil(manager.execute(.nextDisplay, on: window, screens: [area, next]))
        let transferred = try XCTUnwrap(window.frame)
        XCTAssertTrue(next.contains(transferred))
        XCTAssertEqual(transferred.size, box.size)
        XCTAssertNil(manager.execute(.restore, on: window, screens: [area, next]))
        XCTAssertEqual(window.frame, box)
        XCTAssertFalse(owner.isVisible)
    }

    func testOuterEdgesAndSharedDisplaySeams() {
        let bounds = CGRect(x: -1600, y: -120, width: 1600, height: 900)
        let left = WindowDisplay(bounds: bounds, visibleArea: bounds.insetBy(dx: 20, dy: 30))
        let other = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let right = WindowDisplay(bounds: other, visibleArea: other)
        for offset in [-8.0, -1, -0.5, 0, 0.5, 1] {
            let point = CGPoint(x: bounds.maxX + offset, y: bounds.midY)
            XCTAssertEqual(WindowDisplay.containing(point, in: [left]), left)
            XCTAssertEqual(WindowCommand.edge(at: point, in: bounds), .right)
        }
        let outside = CGPoint(x: bounds.maxX + 1.01, y: bounds.midY)
        XCTAssertNil(WindowDisplay.containing(outside, in: [left]))
        XCTAssertNil(WindowCommand.edge(at: outside, in: bounds))
        for screens in [[left, right], [right, left]] {
            XCTAssertEqual(WindowDisplay.containing(CGPoint(x: -0.5, y: 200), in: screens), left)
            XCTAssertEqual(WindowDisplay.containing(CGPoint(x: 0, y: 200), in: screens), right)
            XCTAssertEqual(WindowDisplay.containing(CGPoint(x: 0, y: -60), in: screens), left)
        }
        let bottomRight = CGPoint(x: bounds.maxX, y: bounds.maxY)
        XCTAssertEqual(WindowDisplay.containing(bottomRight, in: [left]), left)
        XCTAssertEqual(WindowCommand.edge(at: bottomRight, in: bounds), .bottomRight)
        let nearCorner = CGPoint(x: bounds.maxX - 10, y: bounds.minY + 45)
        XCTAssertNil(WindowCommand.edge(at: nearCorner, in: bounds))
        XCTAssertEqual(WindowCommand.edge(at: nearCorner, in: bounds, retaining: .topRight), .topRight)
        XCTAssertEqual(WindowCommand.edge(at: nearCorner, in: bounds, retaining: .right), .right)
    }

    func testDragConfirmsLateMotionAndRetainsOnlyAnActiveEdge() {
        let screen = WindowDisplay(bounds: CGRect(x: 0, y: 0, width: 1000, height: 800),
                                   visibleArea: CGRect(x: 0, y: 24, width: 960, height: 750))
        let start = CGRect(x: 80, y: 240, width: 400, height: 300)
        var drag = WindowDrag(start: start, down: CGPoint(x: 280, y: 254))
        func point(_ x: CGFloat) -> CGPoint { CGPoint(x: x, y: 254) }
        drag.update(at: point(690), windowFrame: nil, displays: [screen])
        drag.update(at: point(990), windowFrame: start, displays: [screen])
        XCTAssertFalse(drag.moved)
        drag.update(at: point(990), windowFrame: start.offsetBy(dx: 40, dy: 0), displays: [screen])
        XCTAssertTrue(drag.moved)
        XCTAssertNil(drag.tile)
        drag.update(at: point(999.5), windowFrame: nil, displays: [screen])
        XCTAssertEqual(drag.edge, .right)
        let target = CGRect(x: 480, y: 24, width: 480, height: 750)
        XCTAssertEqual(drag.tile, target)
        drag.update(at: point(988), windowFrame: nil, displays: [screen])
        XCTAssertEqual(drag.tile, target)
        drag.update(at: point(987.5), windowFrame: nil, displays: [screen])
        XCTAssertNil(drag.tile)
        drag.update(at: point(989), windowFrame: nil, displays: [screen])
        XCTAssertNil(drag.tile)

        let adjacent = WindowDisplay(bounds: screen.bounds.offsetBy(dx: 1000, dy: 0),
                                     visibleArea: screen.visibleArea.offsetBy(dx: 1000, dy: 0))
        drag.update(at: point(999), windowFrame: nil, displays: [screen, adjacent])
        drag.update(at: point(1010), windowFrame: nil, displays: [screen, adjacent])
        XCTAssertNil(drag.tile)
        drag.update(at: point(1000), windowFrame: nil, displays: [screen, adjacent])
        XCTAssertEqual(drag.edge, .left)
        XCTAssertEqual(drag.tile?.minX, 1000)
    }

    func testSelectionResizeAndUnrelatedMovementDoNotSnap() {
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 700)
        let screen = WindowDisplay(bounds: bounds, visibleArea: bounds)
        let start = CGRect(x: 80, y: 300, width: 420, height: 290)
        let down = CGPoint(x: 150, y: 314), edge = CGPoint(x: bounds.maxX, y: down.y)
        var drag = WindowDrag(start: start, down: down)
        for frame in [start, start.offsetBy(dx: 1, dy: 0), start.offsetBy(dx: -70, dy: 0),
                      start.offsetBy(dx: 0, dy: 50), CGRect(x: 160, y: 300, width: 340, height: 290)] {
            drag.update(at: edge, windowFrame: frame, displays: [screen])
            XCTAssertFalse(drag.moved)
            XCTAssertNil(drag.tile)
        }
        drag.update(at: edge, windowFrame: start.offsetBy(dx: 70, dy: 0), displays: [screen])
        XCTAssertEqual(drag.edge, .right)
    }

    func testMouseDownRecoversAStaleWindowSnapshotWithoutQueryingOrdinaryClicks() {
        let stale = CGRect(x: 150, y: 288, width: 800, height: 815)
        let current = CGRect(x: 800, y: 30, width: 800, height: 815)
        let down = CGPoint(x: 1200, y: 44)
        var reads = 0
        func focused() -> CGRect? { reads += 1; return current }
        XCTAssertEqual(WindowDrag.startFrame(at: down, reported: current, focusedFrame: focused()), current)
        XCTAssertNil(WindowDrag.startFrame(at: CGPoint(x: 1200, y: 400), reported: current, focusedFrame: focused()))
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(WindowDrag.startFrame(at: down, reported: stale, focusedFrame: focused()), current)
        XCTAssertEqual(reads, 1)
        XCTAssertNil(WindowDrag.startFrame(at: down, reported: stale, focusedFrame: nil))
        XCTAssertNil(WindowDrag.startFrame(at: down, reported: stale, focusedFrame: stale))
    }

    func testDragWithRebasedWindowOriginRequiresCorrelatedMovementAfterTheJump() {
        let display = WindowDisplay(bounds: CGRect(x: 0, y: 0, width: 1600, height: 900),
                                    visibleArea: CGRect(x: 0, y: 30, width: 1600, height: 816))
        let start = CGRect(x: 800, y: 30, width: 800, height: 815)
        var drag = WindowDrag(start: start, down: CGPoint(x: 1200, y: 44))
        let jump = CGRect(x: 105, y: 331, width: 800, height: 815)
        drag.update(at: CGPoint(x: 1156, y: 88), windowFrame: jump, displays: [display])
        drag.update(at: CGPoint(x: 1133, y: 110), windowFrame: jump, displays: [display])
        XCTAssertFalse(drag.moved)
        drag.update(at: CGPoint(x: 1111, y: 132), windowFrame: jump.offsetBy(dx: -44, dy: 44), displays: [display])
        XCTAssertTrue(drag.moved)
        XCTAssertEqual(drag.start, start)
        drag.update(at: CGPoint(x: display.bounds.minX, y: 150), windowFrame: nil, displays: [display])
        XCTAssertEqual(drag.edge, .left)
    }

    func testDragUsesSettledSizeOnlyAfterTwoFramesTranslateTogether() {
        let bounds = CGRect(x: 0, y: 0, width: 1600, height: 900)
        let display = WindowDisplay(bounds: bounds, visibleArea: bounds)
        let stale = CGRect(x: 800, y: 30, width: 500, height: 392)
        var drag = WindowDrag(start: stale, down: CGPoint(x: 1200, y: 44))
        let first = CGRect(x: 777, y: 51, width: 800, height: 815)
        drag.update(at: CGPoint(x: 1178, y: 66), windowFrame: first, displays: [display])
        XCTAssertFalse(drag.moved)
        XCTAssertEqual(drag.start, stale)
        drag.update(at: CGPoint(x: 1156, y: 88), windowFrame: first.offsetBy(dx: -22, dy: 22), displays: [display])
        XCTAssertTrue(drag.moved)
        XCTAssertEqual(drag.start, CGRect(origin: stale.origin, size: first.size))

        var resize = WindowDrag(start: stale, down: CGPoint(x: stale.minX, y: stale.minY))
        for step in 1...6 {
            let delta = CGFloat(step * 20)
            let frame = CGRect(x: stale.minX - delta, y: stale.minY, width: stale.width + delta, height: stale.height)
            resize.update(at: frame.origin, windowFrame: frame, displays: [display])
            XCTAssertFalse(resize.moved)
        }
    }

    @MainActor func testFrameCorrectionRemeasuresAfterSizeAndPositionChanges() {
        var frame = CGRect(x: 100, y: 60, width: 450, height: 350)
        let target = CGRect(x: 800, y: 24, width: 800, height: 850)
        var allowResize = false
        let success = ManagedWindow.applyFrame(target, from: frame, read: { frame }, move: {
            frame.origin = target.origin
        }, resize: {
            if allowResize {
                frame.size = target.size
                frame.origin.x -= 50
            }
            allowResize = true
        })
        XCTAssertTrue(success)
        XCTAssertEqual(frame, target)
    }

    @MainActor func testFrameCorrectionRejectsMissingOrPermanentlyConstrainedGeometry() {
        let current = CGRect(x: 20, y: 20, width: 400, height: 400)
        let target = current.offsetBy(dx: 400, dy: 0)
        var writes = 0
        XCTAssertFalse(ManagedWindow.applyFrame(target, from: current, read: { current }, move: { writes += 1 }, resize: {}))
        XCTAssertLessThanOrEqual(writes, 4)
        XCTAssertFalse(ManagedWindow.applyFrame(target, from: current, read: { nil }, move: {}, resize: {}))
        XCTAssertTrue(ManagedWindow.applyFrame(target, from: current, read: { target.insetBy(dx: 0, dy: 0.5) },
                                                move: {}, resize: {}))
    }

    @MainActor func testApplyAcrossProcessesAndRestore() async throws {
        guard let path = ProcessInfo.processInfo.environment["SHOUBIAN_WINDOW_FIXTURE"] else {
            throw XCTSkip("仅在指定窗口验收应用时运行")
        }
        _ = NSApplication.shared
        let bundle = URL(fileURLWithPath: path)
        XCTAssertEqual(Bundle(url: bundle)?.bundleIdentifier, "com.shoubian.fixture.window-layout")
        guard Bundle(url: bundle)?.bundleIdentifier == "com.shoubian.fixture.window-layout" else { return }
        guard AXIsProcessTrusted() else { throw XCTSkip("测试宿主未获辅助功能权限") }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        let fixture = try await NSWorkspace.shared.openApplication(at: bundle, configuration: config)
        defer { fixture.terminate() }
        var target: ManagedWindow?
        for _ in 0..<40 {
            target = ManagedWindow.focused(in: fixture)
            if target != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let window = try XCTUnwrap(target), original = try XCTUnwrap(window.frame)
        let suite = UUID().uuidString, prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let manager = WindowManager(defaults: prefs)
        manager.dragEnabled = false
        manager.enabled = true
        for cmd in WindowCommand.allCases {
            let before = try XCTUnwrap(window.frame)
            guard cmd.destination(for: before, screens: WindowCoordinates.visibleAreas, original: original) != nil else { continue }
            manager.perform(cmd, on: fixture)
            // 辅助功能调整可能带有动画，自动隐藏的程序坞也可能占用一个逻辑点。
            func matches(_ frame: CGRect?) -> Bool {
                guard let frame, let expected = cmd.destination(for: before, screens: WindowCoordinates.visibleAreas, original: original) else { return false }
                if cmd.changesDisplay {
                    // 目标应用在副屏上可能为菜单栏和程序坞预留不同的空间。
                    let areas = WindowCoordinates.visibleAreas
                    guard let to = WindowCommand.screenIndex(for: expected, in: areas),
                          WindowCommand.screenIndex(for: frame, in: areas) == to else { return false }
                    return areas[to].insetBy(dx: -1, dy: -1).contains(frame) &&
                        abs(frame.minX - expected.minX) <= 1 && abs(frame.width - expected.width) <= 1 &&
                        abs(frame.minY - expected.minY) <= NSStatusBar.system.thickness + 12 &&
                        abs(frame.height - expected.height) <= 96
                }
                return abs(frame.minX - expected.minX) <= 1 && abs(frame.minY - expected.minY) <= 1 &&
                    abs(frame.width - expected.width) <= 1 && abs(frame.height - expected.height) <= 1
            }
            for _ in 0..<40 {
                if matches(window.frame) { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertTrue(matches(window.frame), "\(cmd.title): \(String(describing: window.frame)) / \(WindowCoordinates.visibleAreas)")
        }
        XCTAssertEqual(window.frame, original)
        manager.ignore(fixture)
        manager.perform(.maximize, on: fixture)
        XCTAssertEqual(window.frame, original)
        manager.include("com.shoubian.fixture.window-layout")
        manager.dragEnabled = true
        defer { manager.enabled = false }
        NSApp.yieldActivation(to: fixture)
        fixture.activate(options: [])
        for _ in 0..<30 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == fixture.processIdentifier { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await verifyDrag(manager: manager, window: window, in: fixture, original: original)
    }
    @MainActor private func verifyDrag(manager: WindowManager, window: ManagedWindow,
                                       in fixture: NSRunningApplication, original: CGRect) async throws {
        guard CGPreflightPostEventAccess(), let pointer = CGEvent(source: nil)?.location,
              let display = WindowCoordinates.displays.first(where: { $0.visibleArea.contains(original) }) else {
            throw XCTSkip("拖动测试需要事件权限和可见的测试窗口")
        }
        defer { CGWarpMouseCursorPosition(pointer) }
        let area = display.visibleArea
        @discardableResult func waitUntil(samples: Int = 1, _ condition: () -> Bool) async throws -> Bool {
            var consecutive = 0
            for _ in 0..<80 {
                consecutive = condition() ? consecutive + 1 : 0
                if consecutive >= samples { return true }
                try await Task.sleep(for: .milliseconds(20))
            }
            return false
        }
        func drag(from start: CGPoint, in sourceFrame: CGRect, to end: CGPoint, releaseAt: CGPoint? = nil) async throws {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == fixture.processIdentifier else { throw XCTSkip("测试窗口已失去焦点") }
            func frameAtStart() -> CGRect? {
                let number = NSWindow.windowNumber(at: WindowCoordinates.flip(CGRect(origin: start, size: .zero)).origin,
                                                   belowWindowWithWindowNumber: 0)
                guard number > 0, let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]],
                      let row = rows.first, row[kCGWindowOwnerPID as String] as? pid_t == fixture.processIdentifier,
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
                return CGRect(dictionaryRepresentation: bounds)
            }
            func post(_ type: CGEventType, _ point: CGPoint) {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            // 合成按下前，先确认实际显示的标题栏已经到位，避免把点击发给内容区或其他窗口。
            post(.mouseMoved, start)
            let ready = try await waitUntil(samples: 2) { frameAtStart()?.matchesWindowFrame(sourceFrame) == true }
            guard let visible = frameAtStart(), NSWorkspace.shared.frontmostApplication?.processIdentifier == fixture.processIdentifier
            else { throw XCTSkip("拖动起点被其他窗口遮挡") }
            guard ready, visible.matchesWindowFrame(sourceFrame) else { return XCTFail("拖动前窗口实测 \(visible)，预期 \(sourceFrame)") }
            var last = start
            post(.leftMouseDown, start)
            defer { post(.leftMouseUp, last) }
            for step in 1...18 {
                try await Task.sleep(for: .milliseconds(25))
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == fixture.processIdentifier else { throw XCTSkip("测试窗口已失去焦点") }
                let fraction = CGFloat(step) / 18
                last = CGPoint(x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction)
                post(.leftMouseDragged, last)
            }
            try await Task.sleep(for: .milliseconds(120))
            if let releaseAt { last = releaseAt }
        }
        let title = CGPoint(x: original.midX, y: original.minY + 14)
        let expected = try XCTUnwrap(WindowCommand.right.destination(for: original, screens: [area], original: nil))
        try await drag(from: title, in: original, to: CGPoint(x: display.bounds.maxX - 1, y: area.midY),
                       releaseAt: CGPoint(x: display.bounds.maxX - 10, y: area.midY))
        let snapped = try await waitUntil(samples: 16) {
            manager.originals[window] == original && window.frame?.matchesWindowFrame(expected) == true
        }
        let tile = try XCTUnwrap(window.frame)
        XCTAssertEqual(manager.originals[window], original, "本次拖动应由被测管理器记录还原位置")
        XCTAssertEqual(tile.minX, area.midX, accuracy: 1)
        XCTAssertEqual(tile.width, area.width / 2, accuracy: 1)
        XCTAssertEqual(tile.height, area.height, accuracy: 1)
        guard snapped else { return XCTFail("右半屏未稳定，实测 \(tile)，预期 \(expected)") }
        guard manager.originals[window] == original else { return }
        manager.perform(.restore, on: fixture)
        XCTAssertEqual(window.frame, original)
        manager.perform(.right, on: fixture)
        try await waitUntil { window.frame?.matchesWindowFrame(expected) == true }
        let placed = try XCTUnwrap(window.frame)
        guard placed.matchesWindowFrame(expected) else { return XCTFail("再次贴靠后实测 \(placed)，预期 \(expected)") }
        try await drag(from: CGPoint(x: placed.midX, y: placed.minY + 14), in: placed, to: CGPoint(x: area.midX, y: area.midY))
        let restored = try await waitUntil(samples: 16) { manager.originals[window] == nil && window.frame?.size == original.size }
        XCTAssertTrue(restored, "拖离边缘后应稳定保持原始尺寸")
        XCTAssertEqual(window.frame?.size, original.size)
        XCTAssertNil(manager.originals[window], "拖离边缘后应完成还原")
    }

}
