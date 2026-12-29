import XCTest
@testable import PuarMobile
import PuarShared

/// Puar iOS 应用层与核心跨端模型在 iOS Simulator 环境下的单元测试。
@MainActor
final class PuarMobileAppTests: XCTestCase {

    func testViewModelInitializationAndNotesVaultCrud() {
        let vm = PuarMobileViewModel()
        let initialCount = vm.activeDeskRecords.count
        XCTAssertGreaterThanOrEqual(initialCount, 1)

        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let customId = "ios-sim-test-\(UUID().uuidString.lowercased())"
        let record = SyncDeskRecord(
            id: customId,
            kind: SyncDeskRecord.kindNote,
            title: "模拟器集成验证笔记",
            body: "验证正文与标签自动提取 #iOS原生 #Handwork",
            created: now,
            updated: now,
            pinned: true
        )
        vm.saveDeskRecord(record)

        let saved = vm.activeDeskRecords.first(where: { $0.id == customId })
        XCTAssertNotNil(saved)
        XCTAssertEqual(saved?.tags, ["iOS原生", "Handwork"])

        let expectedMdURL = vm.notesVault.notesDirURL.appendingPathComponent("\(customId).md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedMdURL.path))

        // 验证软删除自动清理本地 .md 文稿并从活跃列表隐藏
        vm.softDeleteDeskRecord(id: customId)
        XCTAssertNil(vm.activeDeskRecords.first(where: { $0.id == customId }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: expectedMdURL.path))
    }

    func testPriorityThemeAndTodoSortingInApp() {
        let tLow = SyncDeskRecord(id: "a", kind: "todo", title: "低优", created: 1, updated: 10, priority: TodoPriority.low.rawValue)
        let tHigh = SyncDeskRecord(id: "b", kind: "todo", title: "高优", created: 1, updated: 5, priority: TodoPriority.high.rawValue)
        let tMed = SyncDeskRecord(id: "c", kind: "todo", title: "中优", created: 1, updated: 8, priority: TodoPriority.medium.rawValue)
        let sorted = [tLow, tMed, tHigh].sorted(by: SyncDeskRecord.compareTodos)
        XCTAssertEqual(sorted.map(\.id), ["b", "c", "a"])

        let colors = HandworkTheme.priorityColors(for: .high)
        XCTAssertNotNil(colors.badgeFill)
    }

    func testQuickTodoCreationLinkedNoteAndClipToNote() throws {
        let vm = PuarMobileViewModel()

        // 1. 验证 1 秒速记创建待办（空白拦截与高优先级落盘）
        XCTAssertNil(vm.quickCreateTodo(title: "   \n  ", priority: .high))

        let scheduledTime = Int64(Date().timeIntervalSince1970 * 1000) + 3_600_000
        let createdTodo = try XCTUnwrap(
            vm.quickCreateTodo(
                title: "完成跨端速贴键盘验收",
                priority: .high,
                scheduledMillis: scheduledTime
            )
        )
        XCTAssertEqual(createdTodo.kind, SyncDeskRecord.kindTodo)
        XCTAssertEqual(createdTodo.priority, TodoPriority.high.rawValue)
        XCTAssertEqual(createdTodo.scheduled, scheduledTime)
        XCTAssertNotNil(vm.activeDeskRecords.first(where: { $0.id == createdTodo.id }))

        // 2. 验证为待办一键新建关联 Markdown 笔记并自动跳转
        let linkedNote = vm.createLinkedNote(for: createdTodo, navigateToNote: true)
        XCTAssertEqual(linkedNote.kind, SyncDeskRecord.kindNote)
        XCTAssertEqual(linkedNote.title, "完成跨端速贴键盘验收")
        XCTAssertTrue(linkedNote.tags.contains("待办关联"))
        XCTAssertEqual(vm.selectedMainTab, 2)
        XCTAssertEqual(vm.jumpToNoteId, linkedNote.id)

        let refreshedTodo = try XCTUnwrap(vm.activeDeskRecords.first(where: { $0.id == createdTodo.id }))
        XCTAssertTrue(refreshedTodo.noteIDs.contains(linkedNote.id))

        // 3. 验证剪贴板文本一键存为本地 Markdown 笔记
        XCTAssertNil(vm.saveClipTextAsNote("   "))
        let clipNote = try XCTUnwrap(
            vm.saveClipTextAsNote("# 跨端剪贴板语义卡片纪要\n\n支持颜色圆角色块、链接域名胶囊与原图双指缩放灯箱。")
        )
        XCTAssertEqual(clipNote.kind, SyncDeskRecord.kindNote)
        XCTAssertEqual(clipNote.title, "跨端剪贴板语义卡片纪要")
        XCTAssertTrue(clipNote.tags.contains("剪贴板摘录"))

        let clipMdURL = vm.notesVault.notesDirURL.appendingPathComponent("\(clipNote.id).md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: clipMdURL.path))

        // 清理本次测试创建的临时待办与笔记
        vm.softDeleteDeskRecord(id: createdTodo.id)
        vm.softDeleteDeskRecord(id: linkedNote.id)
        vm.softDeleteDeskRecord(id: clipNote.id)

        // 4. 验证 HandworkThemeManager 全部 6 套品牌主题色切换与持久化完整性
        let suiteName = "com.tiwei.puar.mobile.theme.test.\(UUID().uuidString)"
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("puar_app_theme_\(UUID().uuidString)", isDirectory: true)
        let suiteDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            suiteDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let isolatedStorage = SharedAppGroupStorage(customRootURL: tempDir, customDefaults: suiteDefaults)
        let themeManager = HandworkThemeManager(storage: isolatedStorage)
        XCTAssertEqual(PuarThemeAccentPreset.allPresets.count, 6)

        // 先切换至石墨色以确保后续遍历第一项松绿时同样完整覆盖切换分支
        themeManager.select(PuarThemeAccentPreset.graphiteSlateRGB)
        for preset in PuarThemeAccentPreset.allPresets {
            themeManager.select(preset.rgb)
            XCTAssertEqual(themeManager.accentRGB, preset.rgb)
            XCTAssertEqual(themeManager.currentPresetName, preset.name)
            XCTAssertEqual(themeManager.palette.baseRGB, preset.rgb)
            XCTAssertEqual(isolatedStorage.accentThemeRGB, preset.rgb)
        }

        // 验证重新初始化时从共享存储恢复最新主题色
        themeManager.select(PuarThemeAccentPreset.roseCrimsonRGB)
        let restoredManager = HandworkThemeManager(storage: isolatedStorage)
        XCTAssertEqual(restoredManager.accentRGB, PuarThemeAccentPreset.roseCrimsonRGB)
        XCTAssertEqual(restoredManager.currentPresetName, "玫红")
    }
}
