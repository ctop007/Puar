import AppKit
import XCTest
@testable import Shoubian

final class TodoPriorityAndSortingTests: XCTestCase {
    private func makeDatabaseURL() -> (root: URL, db: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (root, root.appendingPathComponent("organizer.sqlite"))
    }

    func testPriorityThemePersistsCustomColorsPresetsAndContrast() throws {
        let suite = "shoubian.todo.priority." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let theme = TodoPriorityTheme(defaults: defaults)
        XCTAssertTrue(theme.isDefault)
        XCTAssertEqual(theme.activePreset, .default)
        XCTAssertNil(theme.palette(for: .none))

        // 切换预设并验证持久化。
        let warm = try XCTUnwrap(TodoPriorityGradientPreset.all.first { $0.id == "warm" })
        theme.applyPreset(warm)
        XCTAssertEqual(theme.activePreset, warm)
        let reopened = TodoPriorityTheme(defaults: defaults)
        XCTAssertEqual(reopened.highRGB, warm.high)
        XCTAssertEqual(reopened.mediumRGB, warm.medium)
        XCTAssertEqual(reopened.lowRGB, warm.low)

        // 单独自定义 1-3 档颜色后不再命中固定预设。
        theme.setColor(0x991122, for: .high)
        theme.setColor(0x228833, for: .medium)
        theme.setColor(0x1144AA, for: .low)
        XCTAssertNil(theme.activePreset)
        XCTAssertFalse(theme.isDefault)
        let reloaded = TodoPriorityTheme(defaults: defaults)
        XCTAssertEqual(reloaded.rgb(for: .high), 0x991122)
        XCTAssertEqual(reloaded.rgb(for: .medium), 0x228833)
        XCTAssertEqual(reloaded.rgb(for: .low), 0x1144AA)

        // 异常值自动回退到默认梯度。
        defaults.set(-10, forKey: "todo.priority.rgb.high")
        defaults.set(0x1FFFFFF, forKey: "todo.priority.rgb.low")
        let recovered = TodoPriorityTheme(defaults: defaults)
        XCTAssertEqual(recovered.highRGB, TodoPriorityGradientPreset.default.high)
        XCTAssertEqual(recovered.lowRGB, TodoPriorityGradientPreset.default.low)

        // 验证预设与极端颜色在浅色和深色外观下均保持清晰对比度。
        let testColors: [UInt32] = TodoPriorityGradientPreset.all.flatMap { [$0.high, $0.medium, $0.low] } + [0xFFFFFF, 0x000000, 0xFFFF00]
        for rgb in testColors {
            for tier in TodoPriority.levels {
                let palette = TodoPriorityColorPalette(rgb: rgb, tier: tier)
                for style in [NSAppearance.Name.aqua, .darkAqua] {
                    let appearance = try XCTUnwrap(NSAppearance(named: style))
                    func luminance(_ c: NSColor) throws -> CGFloat {
                        var resolved: NSColor?
                        appearance.performAsCurrentDrawingAppearance { resolved = c.usingColorSpace(.sRGB) }
                        let value = try XCTUnwrap(resolved)
                        func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
                        return 0.2126 * linear(value.redComponent) + 0.7152 * linear(value.greenComponent) + 0.0722 * linear(value.blueComponent)
                    }
                    let inkL = try luminance(palette.nsInk)
                    let softL = try luminance(palette.nsSoft)
                    let ratio = (max(inkL, softL) + 0.05) / (min(inkL, softL) + 0.05)
                    XCTAssertGreaterThanOrEqual(ratio, 4.2, "档位 \(tier) 颜色 \(String(format: "%06X", rgb)) 对比度不足")
                }
            }
        }
    }

    @MainActor func testPrioritySortingManualReorderAndPicturePreservation() throws {
        let (root, db) = makeDatabaseURL()
        defer { try? FileManager.default.removeItem(at: root) }

        let desk = OrganizerController(database: db)
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6wWQAAAAASUVORK5CYII=")!
        var todoWithPic = DeskItem(kind: .todo, title: "带图待办", body: "![图](pic-1)", images: ["pic-1": png])
        let low = DeskItem(kind: .todo, title: "低优先级", priority: .low)
        let high = DeskItem(kind: .todo, title: "高优先级", priority: .high)
        let medium = DeskItem(kind: .todo, title: "中优先级", priority: .medium)
        todoWithPic.priority = .none

        XCTAssertTrue(desk.save(todoWithPic))
        XCTAssertTrue(desk.save(low))
        XCTAssertTrue(desk.save(high))
        XCTAssertTrue(desk.save(medium))

        // 默认按 1档 -> 2档 -> 3档 -> 无 排序。
        XCTAssertEqual(desk.pendingTodos.map(\.title), ["高优先级", "中优先级", "低优先级", "带图待办"])

        // 修改优先级后自动归位到新档位顶部。
        let target = try XCTUnwrap(desk.pendingTodos.last)
        XCTAssertTrue(desk.setPriority(target, to: .high))
        XCTAssertEqual(desk.pendingTodos.prefix(2).map(\.priority), [.high, .high])
        XCTAssertEqual(desk.pendingTodos.first?.title, "带图待办")

        // 同档位手动拖动排序（将「高优先级」拖到「带图待办」之前）。
        let current = desk.pendingTodos
        XCTAssertTrue(desk.moveTodo(id: current[1].id, to: current[0].id, in: current))
        XCTAssertEqual(desk.pendingTodos.prefix(2).map(\.title), ["高优先级", "带图待办"])

        // 跨档位拖动（将「低优先级」拖到「高优先级」的位置，自动继承 1档 优先级并停留在首位）。
        let beforeCross = desk.pendingTodos
        let lowItem = try XCTUnwrap(beforeCross.first { $0.title == "低优先级" })
        let firstItem = try XCTUnwrap(beforeCross.first)
        XCTAssertTrue(desk.moveTodo(id: lowItem.id, to: firstItem.id, in: beforeCross))
        XCTAssertEqual(desk.pendingTodos.first?.title, "低优先级")
        XCTAssertEqual(desk.pendingTodos.first?.priority, .high)

        // 重排不能丢失任何关联图片数据。
        let reloadedWithPic = try XCTUnwrap(desk.items.first { $0.title == "带图待办" })
        let hydrated = try desk.withPictures(reloadedWithPic)
        XCTAssertEqual(hydrated.images?["pic-1"], png)
    }

    func testMixedPlannedAndUnplannedItemsHaveOneStableOrder() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let early = DeskItem(kind: .todo, title: "早", updated: base, scheduled: base)
        let late = DeskItem(kind: .todo, title: "晚", updated: base.addingTimeInterval(2), scheduled: base.addingTimeInterval(60))
        let loose = DeskItem(kind: .todo, title: "未安排", updated: base.addingTimeInterval(1))
        for order in [[early, late, loose], [early, loose, late], [late, early, loose],
                      [late, loose, early], [loose, early, late], [loose, late, early]] {
            XCTAssertEqual(order.sorted(by: DeskItem.compareTodos), [early, late, loose])
        }
    }

    @MainActor func testReorderInRecentAndFilteredListsKeepsHiddenTasksInOrder() throws {
        let (root, db) = makeDatabaseURL()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try OrganizerStore(url: db)
        for i in 1...12 {
            try store.save(DeskItem(kind: .todo, title: "待办 \(i)", updated: Date(timeIntervalSince1970: Double(i))))
        }
        let desk = OrganizerController(database: db)
        desk.openStore()
        let original = desk.pendingTodos
        let visible = desk.recent
        XCTAssertTrue(desk.moveTodo(id: visible[9].id, to: visible[0].id, in: visible))
        var expected = original.map(\.id)
        expected.insert(expected.remove(at: 9), at: 0)
        XCTAssertEqual(desk.pendingTodos.map(\.id), expected)
        let ordered = desk.pendingTodos
        let filtered = [ordered[1], ordered[5], ordered[8]]
        XCTAssertTrue(desk.moveTodo(id: filtered[0].id, to: filtered[2].id, in: filtered))
        expected.insert(expected.remove(at: 1), at: 8)
        XCTAssertEqual(desk.pendingTodos.map(\.id), expected)
        XCTAssertEqual(try OrganizerStore(url: db).items().sorted(by: DeskItem.compareTodos).map(\.id), expected)
    }

    @MainActor func testReorderingFromOldWindowRollsBackEveryOtherRow() throws {
        let (root, db) = makeDatabaseURL()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try OrganizerStore(url: db)
        for i in 1...4 {
            try store.save(DeskItem(kind: .todo, title: "待办 \(i)", updated: Date(timeIntervalSince1970: Double(i))))
        }
        let desk = OrganizerController(database: db)
        desk.openStore()
        let stale = desk.pendingTodos
        var external = stale[0]
        external.priority = .high
        external.updated = .now
        try store.save(external, replacing: stale[0].updated)
        // 冲突项在拖动后排到最后，其他行即使已经写入也必须回滚。
        XCTAssertFalse(desk.moveTodo(id: external.id, to: stale[3].id, in: stale))
        XCTAssertEqual(desk.message, DeskRevisionConflict().localizedDescription)
        XCTAssertTrue(try store.items().allSatisfy { $0.sortOrder == nil })
        XCTAssertEqual(desk.pendingTodos.first, external)
        XCTAssertFalse(desk.moveTodo(id: external.id, to: stale[3].id, in: stale))
        let current = desk.pendingTodos
        try store.remove(current[2].id)
        XCTAssertFalse(desk.moveTodo(id: current[3].id, to: current[2].id, in: current))
        XCTAssertEqual(desk.pendingTodos.count, 3)
        XCTAssertTrue(try store.items().allSatisfy { $0.sortOrder == nil })
    }

    @MainActor func testCrossDayReorderKeepsTimeAndSupportsUnscheduledDestination() throws {
        let (root, db) = makeDatabaseURL()
        defer { try? FileManager.default.removeItem(at: root) }
        let desk = OrganizerController(database: db)
        let calendar = Calendar.current
        let today = try XCTUnwrap(calendar.date(bySettingHour: 15, minute: 30, second: 0, of: .now))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: today))
        let first = DeskItem(kind: .todo, title: "整理", scheduled: today, priority: .high)
        let second = DeskItem(kind: .todo, title: "交稿", scheduled: tomorrow.addingTimeInterval(-3600), priority: .medium)
        let loose = DeskItem(kind: .todo, title: "归档")
        for item in [first, second, loose] { XCTAssertTrue(desk.save(item)) }
        var timeline = DeskDay.timeline(desk.pendingTodos, history: false).flatMap(\.items)
        XCTAssertTrue(desk.moveTodo(id: first.id, to: second.id, in: timeline, syncSchedule: true))
        timeline = DeskDay.timeline(desk.pendingTodos, history: false).flatMap(\.items)
        XCTAssertEqual(timeline.map(\.id), [second.id, first.id, loose.id])
        XCTAssertEqual(timeline[1].scheduled, tomorrow)
        XCTAssertEqual(timeline[1].priority, .medium)
        XCTAssertTrue(desk.moveTodo(id: first.id, to: loose.id, in: timeline, syncSchedule: true))
        let moved = try XCTUnwrap(desk.items.first { $0.id == first.id })
        XCTAssertNil(moved.scheduled)
        XCTAssertEqual(moved.priority, .none)
    }

    @MainActor func testRecentShowsUpToTenAndMenuScrollsWhenExceedingTen() async throws {
        _ = NSApplication.shared
        let (root, db) = makeDatabaseURL()
        defer { try? FileManager.default.removeItem(at: root) }

        let desk = OrganizerController(database: db)
        for index in 1...12 {
            let priority: TodoPriority = index <= 3 ? .high : (index <= 6 ? .medium : (index <= 9 ? .low : .none))
            XCTAssertTrue(desk.save(DeskItem(kind: .todo, title: "待办项 \(index)", priority: priority)))
        }

        // recent 最多展示 10 项，pendingTodos 保留全部 12 项且按优先级排布。
        XCTAssertEqual(desk.pendingTodos.count, 12)
        XCTAssertEqual(desk.recent.count, 10)
        XCTAssertEqual(desk.recent.prefix(3).map(\.priority), [.high, .high, .high])
        XCTAssertEqual(desk.recent[3..<6].map(\.priority), [.medium, .medium, .medium])
        XCTAssertEqual(desk.recent[6..<9].map(\.priority), [.low, .low, .low])
        XCTAssertEqual(desk.recent[9].priority, .none)

        // 验证状态栏面板（工具箱首页与独立待办视图）在超过 10 条待办时内置可滚动区域。
        let app = AppDelegate(organizer: desk)
        let suite = "shoubian.menu.todo.scroll." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let menu = MenuPanel(defaults: defaults)
        defer {
            menu.close(restore: false)
            app.brightness.stop()
            app.shortcuts.shutdown()
            defaults.removePersistentDomain(forName: suite)
        }
        let area = CGRect(x: 0, y: 0, width: 960, height: 1100)
        let panel = menu.prepare(app: app, desk: desk, anchor: CGRect(x: 400, y: 1100, width: 20, height: 0), area: area)
        let outer = try XCTUnwrap(panel.contentView as? NSScrollView)

        func nestedScrollView(_ view: NSView) -> NSScrollView? {
            for child in view.subviews {
                if let scroll = child as? NSScrollView { return scroll }
                if let found = nestedScrollView(child) { return found }
            }
            return nil
        }
        func settle() async throws {
            for _ in 0..<5 {
                outer.layoutSubtreeIfNeeded()
                outer.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        for expandedTodo in [false, true] {
            if expandedTodo {
                menu.begin("搜索")
                menu.begin("待办")
            } else {
                menu.selectTab(.toolbox)
            }
            try await settle()
            let inner = try XCTUnwrap(nestedScrollView(outer), "状态栏在 expandedTodo=\(expandedTodo) 时应出现内部滚动列表")
            let docHeight = try XCTUnwrap(inner.documentView).frame.height
            XCTAssertGreaterThan(docHeight, inner.contentSize.height + 20)
        }
    }

    @MainActor func testDragReorderStateResolvesDropTarget() {
        let state = TodoDragReorderState()
        let ids = [UUID(), UUID(), UUID()]
        state.updateFrame(CGRect(x: 0, y: 0, width: 200, height: 30), for: ids[0])
        state.updateFrame(CGRect(x: 0, y: 32, width: 200, height: 30), for: ids[1])
        state.updateFrame(CGRect(x: 0, y: 64, width: 200, height: 30), for: ids[2])

        state.updateDrag(id: ids[0], translationY: 66, orderedIDs: ids)
        XCTAssertEqual(state.draggingID, ids[0])
        XCTAssertEqual(state.dropTargetID, ids[2])
        XCTAssertTrue(state.dropAfter)

        var committed: (UUID, UUID)?
        state.finishDrag { source, target in committed = (source, target) }
        XCTAssertEqual(committed?.0, ids[0])
        XCTAssertEqual(committed?.1, ids[2])
        XCTAssertNil(state.draggingID)
        XCTAssertNil(state.dropTargetID)
        state.updateDrag(id: ids[0], translationY: 66, orderedIDs: ids)
        state.pruneFrames(keeping: Set(ids.prefix(2)))
        XCTAssertNil(state.draggingID)
        XCTAssertNil(state.dropTargetID)
        XCTAssertEqual(state.dragOffsetY, 0)
    }
}
