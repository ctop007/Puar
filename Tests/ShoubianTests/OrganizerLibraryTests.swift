import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Shoubian

final class OrganizerLibraryTests: XCTestCase {
    private func inFolder(_ run: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try run(root)
    }

    // A valid PNG, so the import exercises ImageIO as well as Markdown parsing.
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6wWQAAAAASUVORK5CYII=")!

    @MainActor func testSavingFromTheNativeEditorReturnsTheReopenedNote() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = folder.appendingPathComponent("desk.sqlite")
        let desk = OrganizerController(database: database)
        XCTAssertTrue(desk.save(DeskItem(kind: .note, title: "校对", body: "旧段落")))
        let record = try XCTUnwrap(desk.items.first)
        var saved: DeskItem?
        var closed = false
        let editor = DeskEditor(item: record, existing: true, model: desk, cancel: { closed = true },
                                change: desk.changeEditor, didSave: { saved = $0 })
        let size = NSSize(width: 720, height: 440)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: editor)
        window.contentView = host
        window.setContentSize(size)
        for _ in 0..<4 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
        func bodyField(in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.isEditable, !text.isFieldEditor { return text }
            return view.subviews.lazy.compactMap(bodyField).first
        }
        let body = try XCTUnwrap(bodyField(in: host))
        let revised = "清稿🖋️\n\t第二段"
        body.insertText(revised, replacementRange: NSRange(location: 0, length: body.string.utf16.count))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(window.makeFirstResponder(body))
        let save = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "s",
            charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
        XCTAssertTrue(window.performKeyEquivalent(with: save))
        XCTAssertTrue(closed)
        XCTAssertEqual(saved?.id, record.id)
        XCTAssertEqual(saved?.body, revised)
        XCTAssertEqual(desk.selection, record.id)
        XCTAssertEqual(try OrganizerStore(url: database).items().first?.body, revised)
    }

    @MainActor func testEditedRecordStaysReachableWithoutDroppingMatchingFilters() throws {
        try inFolder { root in
            let url = root.appendingPathComponent("notes.sqlite")
            let desk = OrganizerController(database: url)
            let draft = DeskItem(kind: .note, title: "初稿", tags: ["设计"])
            XCTAssertTrue(desk.save(draft))
            var filters = DeskLibraryFilters(query: "初稿", tag: "设计")
            var edited = try XCTUnwrap(desk.items.first)
            XCTAssertTrue(filters.includes(edited))
            edited.title = "定稿"
            edited.body = "保留  空格\n\n\t还有表情 ✍️"
            try desk.persist(edited, existing: true)
            let saved = try XCTUnwrap(OrganizerStore(url: url).items().first)
            XCTAssertEqual(saved.body, edited.body)
            XCTAssertFalse(filters.includes(saved))
            filters.reveal(saved)
            XCTAssertTrue(filters.includes(saved))
            XCTAssertEqual(filters.query, "")
            XCTAssertEqual(filters.tag, "设计")

            var tasks = DeskLibraryFilters(query: "校样", tag: "编辑", schedule: "今天")
            let task = DeskItem(kind: .todo, title: "交付校样", tags: ["编辑"])
            tasks.reveal(task)
            XCTAssertEqual(tasks, DeskLibraryFilters(query: "校样", tag: "编辑"))
            var changedTag = task
            changedTag.tags = ["印刷"]
            tasks.reveal(changedTag)
            XCTAssertEqual(tasks, DeskLibraryFilters(query: "校样"))
        }
    }

    @MainActor func testOpeningTaskFromAnotherSurfaceRevealsItWithoutCompletingIt() throws {
        try inFolder { root in
            let desk = OrganizerController(database: root.appendingPathComponent("tasks.sqlite"))
            let task = DeskItem(kind: .todo, title: "校对纸样", tags: ["校对"])
            XCTAssertTrue(desk.save(task))
            var filters = DeskLibraryFilters(query: "另外一条", tag: "校对", schedule: "今天")
            let observation = desk.revealRecord.sink { filters.reveal($0) }
            defer { observation.cancel() }

            XCTAssertTrue(desk.selectWorkspaceSection("待办", selection: task.id))
            XCTAssertEqual(desk.selection, task.id)
            XCTAssertEqual(filters, DeskLibraryFilters(query: "", tag: "校对"))
            XCTAssertNil(try XCTUnwrap(desk.items.first { $0.id == task.id }).completed)
        }
    }

    func testLegacyRecordThenTimelineTagSearchAndSQLiteReopen() throws {
        try inFolder { root in
            let old = """
            {"id":"19DCAA01-45B4-4E93-AB25-F207F378CE9B","kind":"todo","title":"周会","body":"讨论春季选题","created":1,"updated":2}
            """
            var task = try JSONDecoder().decode(DeskItem.self, from: Data(old.utf8))
            XCTAssertNil(task.scheduled)
            XCTAssertEqual(task.noteIDs, [])
            task.tags = DeskItem.parseTags(" #编辑，春季,编辑  Work work")
            XCTAssertEqual(task.tags, ["编辑", "春季", "Work"])
            XCTAssertTrue(task.matches("周会 #春 春季选题"))
            XCTAssertFalse(task.matches("周会 #冬"))
            let date = Date(timeIntervalSince1970: 1_800_000_000)
            task.scheduled = date
            let earlier = DeskItem(kind: .todo, title: "校样", scheduled: date.addingTimeInterval(-60))
            let unscheduled = DeskItem(kind: .todo, title: "整理归档")
            let url = root.appendingPathComponent("desk.sqlite")
            let store = try OrganizerStore(url: url)
            for item in [task, unscheduled, earlier] { try store.save(item) }
            let groups = DeskDay.timeline(try OrganizerStore(url: url).items(), history: false)
            XCTAssertEqual(groups.flatMap(\.items), [earlier, task, unscheduled])
            XCTAssertNil(groups.last?.id)
        }
    }

    func testMarkdownRelativePicturesPortableBackupAndExportAfterOriginalRemoved() throws {
        try inFolder { root in
            let picture = root.appendingPathComponent("样张 01.png")
            try png.write(to: picture)
            let source = root.appendingPathComponent("原稿.md")
            let literal = "```md\n![示例](<样张 01.png>)\n```"
            try ("# 春季手记\n\n甲 **重点**\n\n![样张](<样张 01.png>)\n\n乙\n\n" + literal)
                .write(to: source, atomically: true, encoding: .utf8)
            let imported = try DeskMarkdown.read(source)
            XCTAssertEqual(imported.title, "春季手记")
            XCTAssertEqual(Array(try XCTUnwrap(imported.images).values), [png])
            XCTAssertTrue(imported.body.hasSuffix(literal))
            let db = root.appendingPathComponent("desk.sqlite")
            let store = try OrganizerStore(url: db)
            try store.save(imported)
            try FileManager.default.removeItem(at: picture)
            XCTAssertNil(try store.items(includeImages: false).first?.images)
            XCTAssertEqual(try OrganizerStore(url: db).items().first, imported)
            let exported = root.appendingPathComponent("手记.md")
            try store.export(to: exported, markdown: true, noteID: imported.id)
            try store.export(to: exported, markdown: true, noteID: imported.id)
            let file = try String(contentsOf: exported, encoding: .utf8)
            XCTAssertTrue(file.contains("![样张](<shoubian-media/"))
            let again = try DeskMarkdown.read(exported)
            XCTAssertEqual(again.title, imported.title)
            XCTAssertEqual(again.images?.values.first, png)
            XCTAssertTrue(again.body.hasSuffix(literal))
            let embedded = DeskMarkdown.portableBody(imported)
            XCTAssertTrue(embedded.contains("data:image/png;base64,"))
            try embedded.write(to: exported, atomically: true, encoding: .utf8)
            XCTAssertEqual(try DeskMarkdown.read(exported).images?.values.first, png)
            let json = root.appendingPathComponent("全库.json")
            try store.export(to: json, markdown: false)
            let backup = try JSONDecoder().decode(DeskArchive.self, from: Data(contentsOf: json))
            let restored = try OrganizerStore(url: root.appendingPathComponent("新库.sqlite"))
            XCTAssertEqual(try restored.apply(backup, conflict: .skip), 1)
            XCTAssertEqual(try restored.items(), [imported])
        }
    }

    func testImportCopiesPointToCopiedNotesAndRetryIsIdempotent() throws {
        try inFolder { root in
            let store = try OrganizerStore(url: root.appendingPathComponent("desk.sqlite"))
            var note = DeskItem(kind: .note, title: "现场记录")
            var task = DeskItem(kind: .todo, title: "核对记录", noteIDs: [note.id])
            try store.save(note)
            try store.save(task)
            note.body = "带回的新记录"
            task.body = "复核新版"
            let archive = DeskArchive(version: 2, items: [task, note])
            XCTAssertEqual(try store.apply(archive, conflict: .copy), 2)
            let copies = try store.items().filter { $0.id != task.id && $0.id != note.id }
            let copiedNote = try XCTUnwrap(copies.first { $0.kind == .note })
            XCTAssertEqual(copies.first { $0.kind == .todo }?.noteIDs, [copiedNote.id])
            XCTAssertEqual(try store.apply(archive, conflict: .copy), 0)
            XCTAssertEqual(try store.items().count, 4)
        }
    }

    func testLinkSurvivesRenameAndImportMergeButIsRemovedOnNoteDeletion() throws {
        try inFolder { root in
            let store = try OrganizerStore(url: root.appendingPathComponent("desk.sqlite"))
            let task = DeskItem(kind: .todo, title: "定稿")
            let note = DeskItem(kind: .note, title: "校样")
            try store.save(task)
            try store.createLinkedNote(note, for: task)
            let stale = DeskItem(kind: .note, title: "并发新建")
            XCTAssertThrowsError(try store.createLinkedNote(stale, for: task))
            XCTAssertFalse(try store.items().contains { $0.id == stale.id })
            var incoming = note
            incoming.id = UUID()
            incoming.updated = note.updated.addingTimeInterval(60)
            incoming.body = "新版"
            let other = DeskItem(kind: .todo, title: "发给编辑", noteIDs: [incoming.id])
            let archive = DeskArchive(version: 2, items: [other, incoming])
            XCTAssertEqual(try store.apply(archive, conflict: .merge), 2)
            var renamed = try XCTUnwrap(store.items().first { $0.id == note.id })
            renamed.title = "印前校样"
            try store.save(renamed)
            XCTAssertEqual(try store.items().filter { $0.kind == .todo }.map(\.noteIDs), [[note.id], [note.id]])
            try store.remove(renamed)
            XCTAssertTrue(try store.items().allSatisfy { $0.noteIDs.isEmpty })
            XCTAssertNil(try store.pictures(for: note.id))
        }
    }
}
