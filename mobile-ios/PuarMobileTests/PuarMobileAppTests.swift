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
}
