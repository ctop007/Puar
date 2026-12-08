import XCTest
import SQLite3
@testable import Shoubian

final class OrganizerTests: XCTestCase {
    private func withStore(_ work: (OrganizerStore, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("records.sqlite")
        try work(OrganizerStore(url: url), url)
    }

    func testSameNameAcrossArchivesCanBeReviewedAndCopiedOnlyOnce() throws {
        try withStore { store, url in
            let note = DeskItem(kind: .note, title: "周会", body: "周五 15:00")
            var imported = note
            imported.id = UUID()
            imported.body = "周五 15:30"
            imported.updated = note.updated.addingTimeInterval(60)
            let task = DeskItem(kind: .todo, title: note.title)
            try store.save(note)
            let file = try JSONDecoder().decode(DeskArchive.self, from: JSONEncoder().encode(DeskArchive(items: [imported,task])))
            let review = try store.preview(file)
            XCTAssertEqual(review.map(\.local), [[note], []])
            XCTAssertEqual(try store.items(), [note])
            XCTAssertEqual(try store.apply(file, conflict: .skip, reviewed: review), 1)
            let notesFile = DeskArchive(items: [imported])
            XCTAssertEqual(try store.apply(notesFile, conflict: .copy), 1)
            XCTAssertEqual(try store.apply(notesFile, conflict: .copy), 0)
            XCTAssertEqual(Set(try OrganizerStore(url: url).items()), [note, imported, task])
        }
    }

    func testNewerNameMatchKeepsLocalIDAndRejectsChangedReview() throws {
        try withStore { store, _ in
            var local = DeskItem(kind: .note, title: "发布复盘", body: "本机草稿")
            var imported = local
            imported.id = UUID()
            imported.updated = local.updated.addingTimeInterval(60)
            imported.body = "导入版"
            try store.save(local)
            let archive = DeskArchive(items: [imported])
            let stale = try store.preview(archive)
            local.body = "预览期间编辑"
            try store.save(local)
            XCTAssertThrowsError(try store.apply(archive, conflict: .merge, reviewed: stale))
            XCTAssertEqual(try store.items(), [local])
            let review = try store.preview(archive)
            XCTAssertEqual(try store.apply(archive, conflict: .merge, reviewed: review), 1)
            XCTAssertEqual(try store.items().map(\.id), [local.id])
            XCTAssertEqual(try store.items().first?.body, imported.body)
            XCTAssertEqual(try store.apply(archive, conflict: .merge), 0)
        }
    }

    func testAmbiguousNamesAndIncompatibleIDsDoNotOverwrite() throws {
        try withStore { store, _ in
            let a = DeskItem(kind: .note, title: "评审", body: "甲")
            let b = DeskItem(kind: .note, title: "评审", body: "乙")
            var other = DeskItem(kind: .note, title: "评审", body: "文件")
            var wrongKind = a
            wrongKind.kind = .todo
            other.updated = .distantFuture
            wrongKind.updated = .distantFuture
            try store.save(a)
            try store.save(b)
            let archive = DeskArchive(items: [other, wrongKind])
            XCTAssertTrue(try store.preview(archive).allSatisfy { $0.mergeTarget == nil })
            XCTAssertEqual(try store.apply(archive, conflict: .merge), 0)
            XCTAssertEqual(Set(try store.items()), [a, b])
        }
    }

    func testExportReadsWholeStoreBeforeReplacingPreviousArchive() throws {
        try withStore { store, database in
            let folder = database.deletingLastPathComponent()
            let backup = folder.appendingPathComponent("backup.json")
            let markdown = folder.appendingPathComponent("notes.md")
            let todo = DeskItem(kind: .todo, title: "交付清单", body: "校对后保存", completed: Date())
            try store.save(todo)
            try store.export(to: backup, markdown: false)
            let previous = try Data(contentsOf: backup)
            XCTAssertEqual(try JSONDecoder().decode(DeskArchive.self, from: previous).checked(), [todo])
            try store.export(to: markdown, markdown: true)
            XCTAssertEqual(try String(contentsOf: markdown, encoding: .utf8), "- [x] 交付清单\n校对后保存")
            XCTAssertThrowsError(try store.export(to: database, markdown: true))
            let reopened = try OrganizerStore(url: database)
            XCTAssertEqual(try reopened.items(), [todo])

            var handle: OpaquePointer?
            XCTAssertEqual(sqlite3_open(database.path, &handle), SQLITE_OK)
            defer { sqlite3_close(handle) }
            XCTAssertEqual(sqlite3_exec(handle, "UPDATE records SET payload=x'FF'", nil, nil, nil), SQLITE_OK)
            XCTAssertThrowsError(try store.export(to: backup, markdown: false))
            XCTAssertEqual(try Data(contentsOf: backup), previous)
        }
    }

    func testNineLineDraftRemainsUnwrittenUntilSaveAndRestoresAcrossOpen() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("items.sqlite")
        let lines = (1...9).map { "第\($0)行" }
        let draft = splitTodoDraft(lines.joined(separator: "\n"))
        XCTAssertEqual(draft.title, lines[0])
        XCTAssertEqual(draft.body, lines.dropFirst().joined(separator: "\n"))
        let store = try OrganizerStore(url: url)
        XCTAssertTrue(try store.items().isEmpty)
        try store.save(draft)
        var revised = draft
        revised.updated = Date.distantFuture
        revised.completed = Date()
        let archive = DeskArchive(items: [revised])
        XCTAssertEqual(try store.apply(archive, conflict: .skip), 0)
        XCTAssertEqual(try store.apply(archive, conflict: .merge), 1)
        XCTAssertEqual(try OrganizerStore(url: url).items(), [revised])
        XCTAssertEqual(try store.apply(archive, conflict: .copy), 1)
        XCTAssertThrowsError(try store.apply(DeskArchive(items: [revised,revised]), conflict: .copy))
        XCTAssertEqual(try store.items().count, 2)
    }
}
