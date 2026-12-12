import AppKit
import SQLite3
import XCTest
@testable import Shoubian

final class SnippetLibraryTests: XCTestCase {
    private var directory: URL!
    private var database: URL { directory.appendingPathComponent("clipboard.sqlite") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func run(_ sql: String, in db: OpaquePointer?) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw ClipStoreError.database }
    }

    func testStaleEditorCannotOverwriteMoveOrResurrectSnippet() throws {
        let editor = ClipRepository(url: database)
        let other = ClipRepository(url: database)
        let id = try editor.saveSnippet(text: "原文", name: "签名", group: "工作")
        let original = try XCTUnwrap(editor.items(snippets: true).first)
        try other.setSnippetEnabled(false, id: id, group: false)
        try editor.saveSnippet(id: id, text: "已改", name: "签名", group: "工作", replacing: original)
        let changed = try XCTUnwrap(other.items(snippets: true).first)
        XCTAssertFalse(changed.snippetEnabled, "编辑正文不能重置隐藏开关")
        XCTAssertThrowsError(try editor.removeSnippet(original))
        XCTAssertThrowsError(try editor.saveSnippet(id: id, text: "旧稿", name: "签名", group: "新分组", replacing: original))
        XCTAssertEqual(try other.snippetLibrary().groups.map(\.name), ["工作"])
        let moved = try other.createSnippetGroup("个人")
        try other.moveSnippet(id, to: moved)
        XCTAssertThrowsError(try editor.saveSnippet(id: id, text: "新稿", name: "签名", group: "工作", replacing: changed))
        let latest = try XCTUnwrap(other.items(snippets: true).first)
        XCTAssertEqual(latest.group, "个人")
        try other.removeSnippet(latest)
        XCTAssertThrowsError(try editor.saveSnippet(id: id, text: "新稿", name: "签名", group: "工作", replacing: latest))
        XCTAssertTrue(try other.items(snippets: true).isEmpty)
    }

    @MainActor func testDraftKeepsConflictingTextAndSavesCopyOnlyOnce() async throws {
        let suite = "puar.snippets.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        let controller = ClipboardController(defaults: defaults, pasteboard: board, database: database)
        defer { controller.shutdown(); board.releaseGlobally(); defaults.removePersistentDomain(forName: suite) }
        let store = ClipRepository(url: database)
        let id = try store.saveSnippet(text: "原文", name: "校样", group: "印刷")
        let draft = SnippetEditorDraft(item: try XCTUnwrap(store.items(snippets: true).first), group: "常用")
        XCTAssertFalse(draft.hasChanges)
        draft.text = "我的草稿"
        XCTAssertTrue(draft.hasChanges)
        try store.saveSnippet(id: id, text: "另一版本", name: "校样", group: "印刷")
        var finishes = 0
        func submit() { draft.save(using: controller) { finishes += 1 } }
        func settle() async {
            await withCheckedContinuation { done in
                controller.changeSnippets({ _ in () }) { _ in done.resume() }
            }
        }
        submit()
        XCTAssertTrue(draft.saving)
        XCTAssertFalse(draft.canSave)
        await settle()
        XCTAssertTrue(draft.conflict)
        XCTAssertEqual(finishes, 0)
        XCTAssertEqual(draft.text, "我的草稿")
        submit()
        submit()
        await settle()
        XCTAssertEqual(finishes, 1)
        XCTAssertNotEqual(try XCTUnwrap(draft.savedID), id)
        XCTAssertFalse(draft.hasChanges)
        XCTAssertEqual(try store.items(snippets: true).map(\.text), ["另一版本", "我的草稿"])
    }

    func testClipyReadsLiveWALAndKeepsEmptyGroupsOrderAndHiddenItems() throws {
        let url = directory.appendingPathComponent("clipy.sqlite")
        let active = UUID(), empty = UUID(), hidden = UUID(), first = UUID(), second = UUID()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        try run("""
            PRAGMA journal_mode=WAL;
            PRAGMA wal_autocheckpoint=0;
            CREATE TABLE snippetFolders(id TEXT,title TEXT,[index] INT,isEnabled INT);
            CREATE TABLE snippets(id TEXT,folderID TEXT,title TEXT,content TEXT,[index] INT,isEnabled INT);
            CREATE TABLE pasteboardHistories(title TEXT);
            INSERT INTO pasteboardHistories VALUES('只属于 Clipy 历史');
            INSERT INTO snippetFolders VALUES('\(hidden)', '隐藏', 8, 0), ('\(active)', '工作', 2, 1), ('\(empty)', '空组', 5, 1);
            INSERT INTO snippets VALUES('\(second)','\(active)','同名','第一行'||char(13,10)||'第二行  ',9,0);
            INSERT INTO snippets VALUES('\(first)','\(active)','同名','第一行'||char(13,10)||'第二行  ',1,1);
            """, in: db)
        let store = ClipRepository(url: database)
        let archive = try ClipySnippets.read(from: url)
        XCTAssertEqual(archive.groups.map(\.id), [active, empty, hidden])
        XCTAssertEqual(archive.groups[0].snippets.map(\.id), [first, second])
        XCTAssertEqual(archive.groups[0].snippets.map(\.enabled), [true, false])
        XCTAssertFalse(archive.groups[2].enabled)
        XCTAssertEqual(try store.importSnippets(archive), .init(addedGroups: 3, addedSnippets: 2))
        let reopened = try ClipRepository(url: database).snippetArchive()
        XCTAssertEqual(reopened.groups.map(\.name), ["工作", "空组", "隐藏"])
        XCTAssertEqual(reopened.groups[0].snippets.map(\.text), Array(repeating: "第一行\r\n第二行  ", count: 2))
        XCTAssertTrue(try store.items(snippets: false).isEmpty)
        XCTAssertEqual(try store.importSnippets(archive), .init(existingSnippets: 2))
    }

    func testBackupRoundTripKeepsBytesIDsOrderAndOnlyContainsSnippets() throws {
        let store = ClipRepository(url: database)
        let empty = try store.createSnippetGroup("空组")
        let id = try store.saveSnippet(text: "  前缀\u{0}中间\r\n👋\t \n", name: "签名", group: "常用")
        try store.setSnippetEnabled(false, id: empty, group: true)
        try store.setSnippetEnabled(false, id: id, group: false)
        try store.record("仅在历史中出现", source: "合成来源", now: Date(), days: 7, limit: 3)
        let archive = try store.snippetArchive()
        let file = directory.appendingPathComponent("导出.json")
        try Data("旧文件".utf8).write(to: file)
        try archive.write(to: file)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("仅在历史中出现"))
        let target = ClipRepository(url: directory.appendingPathComponent("restore.sqlite"))
        _ = try target.importSnippets(SnippetArchive.read(from: file))
        XCTAssertEqual(try target.snippetArchive(), archive)
        XCTAssertEqual(try target.items(snippets: true).first?.text, "  前缀\u{0}中间\r\n👋\t \n")
        XCTAssertTrue(try target.items(snippets: false).isEmpty)
    }

    func testManualSortingMovingRenamingAndMergingKeepLocalEdits() throws {
        let store = ClipRepository(url: database)
        let home = try store.createSnippetGroup("常用")
        let other = try store.createSnippetGroup("其他")
        let id = UUID(), foreignGroup = UUID()
        let archive = SnippetArchive(groups: [.init(id: foreignGroup, name: "常用", enabled: true,
            snippets: [.init(id: id, name: "原名", text: "导入原文", enabled: true)])])
        XCTAssertEqual(try store.importSnippets(archive), .init(addedSnippets: 1))
        let a = try store.saveSnippet(text: "A", name: "第 2 条", group: "其他")
        let b = try store.saveSnippet(text: "B", name: "第 1 条", group: "其他")
        try store.renameSnippetGroup(home, to: "本地名")
        try store.saveSnippet(id: id, text: "本地修改", name: "第 3 条", group: "本地名")
        try store.moveSnippet(id, to: other)
        try store.move(id, in: .snippets(in: other), by: -1)
        try store.move(other, in: .groups, by: -1)
        XCTAssertEqual(try store.importSnippets(archive), .init(existingSnippets: 1))
        let reopened = ClipRepository(url: database)
        let library = try reopened.snippetLibrary()
        XCTAssertEqual(library.groups.map(\.name), ["其他", "本地名"])
        XCTAssertEqual(library.items.map(\.id), [a, id, b])
        XCTAssertEqual(library.items[1].text, "本地修改")
        let restored = ClipRepository(url: directory.appendingPathComponent("restored.sqlite"))
        _ = try restored.importSnippets(reopened.snippetArchive())
        XCTAssertEqual(try restored.importSnippets(archive), .init(existingSnippets: 1))
        XCTAssertEqual(try restored.snippetLibrary().groups.map(\.name), ["其他", "本地名"])
        try reopened.sortByName(.snippets(in: other))
        XCTAssertEqual(try reopened.items(snippets: true).map(\.id), [b, a, id])
        XCTAssertThrowsError(try reopened.renameSnippetGroup(other, to: "本地名"))
        try reopened.deleteSnippetGroup(library.groups[0])
        let kept = try reopened.snippetLibrary()
        XCTAssertEqual(kept.items.map(\.id), [b, a, id])
        XCTAssertEqual(Set(kept.items.map(\.group)), ["常用"])
        XCTAssertEqual(kept.groups.map(\.name), ["本地名", "常用"])
    }

    func testDropReordersBothDirectionsAndMovesAcrossGroupsAtomically() throws {
        let store = ClipRepository(url: database)
        let a = try store.createSnippetGroup("A"), b = try store.createSnippetGroup("B")
        let one = try store.saveSnippet(text: "一", name: "", group: "A")
        let two = try store.saveSnippet(text: "二", name: "", group: "A")
        let three = try store.saveSnippet(text: "三", name: "", group: "B")
        try store.place(a, in: .groups, at: b)
        try store.place(one, in: .snippets(in: a), at: two)
        XCTAssertEqual(try store.items(snippets: true).map(\.id), [three, two, one])
        try store.place(one, in: .snippets(in: a), at: two)
        XCTAssertEqual(try store.items(snippets: true).map(\.id), [three, one, two])
        try store.place(one, in: .snippets(in: b), at: three)
        XCTAssertThrowsError(try store.place(two, in: .snippets(in: b), at: UUID()))
        XCTAssertEqual(try store.items(snippets: true).map(\.id), [one, three, two])
        try store.place(two, in: .snippets(in: b), at: nil)
        try store.sortByName(.groups)
        let library = try ClipRepository(url: database).snippetLibrary()
        XCTAssertEqual(library.groups.map(\.id), [a, b])
        XCTAssertEqual(library.items.map(\.snippetGroupID), [b, b, b])
        XCTAssertEqual(library.items.map(\.id), [one, three, two])
    }

    func testClipyCanInsertAnotherFolderWithTheSameTitleBeforeAnImportedFolder() throws {
        let store = ClipRepository(url: database)
        let old = SnippetArchive.Folder(id: UUID(), name: "常用", enabled: true,
            snippets: [.init(id: UUID(), name: "同名", text: "先前保存", enabled: true)])
        let added = SnippetArchive.Folder(id: UUID(), name: "常用", enabled: true,
            snippets: [.init(id: UUID(), name: "同名", text: "新增保存", enabled: true)])
        _ = try store.importSnippets(.init(groups: [old]))
        let update = SnippetArchive(groups: [added, old])
        XCTAssertEqual(try store.importSnippets(update), .init(addedGroups: 1, addedSnippets: 1, existingSnippets: 1))
        XCTAssertEqual(try store.importSnippets(update), .init(existingSnippets: 2))
        let library = try store.snippetLibrary()
        XCTAssertEqual(library.groups.map(\.name), ["常用", "常用（2）"])
        XCTAssertEqual(library.items.map(\.snippetGroupID), [old.id, added.id])
    }

    func testBadArchiveAndHistoryIDCollisionDoNotLeavePartialImports() throws {
        let store = ClipRepository(url: database)
        try store.record("本地历史", source: "", now: Date(), days: 1, limit: 2)
        let history = try store.items(snippets: false)
        let collision = try XCTUnwrap(history.first?.id)
        let item = SnippetArchive.Entry(id: UUID(), name: "合法", text: "合法正文", enabled: true)
        let folder = SnippetArchive.Folder(id: UUID(), name: "导入", enabled: true, snippets: [item])
        var archive = SnippetArchive(groups: [folder])
        archive.groups[0].snippets.append(.init(id: collision, name: "", text: "碰撞", enabled: true))
        XCTAssertThrowsError(try store.importSnippets(archive))
        archive.groups[0].snippets = [item, item]
        XCTAssertThrowsError(try store.importSnippets(archive))
        archive.groups[0].snippets = [.init(id: UUID(), name: "", text: String(repeating: "a", count: 65537), enabled: true)]
        XCTAssertThrowsError(try store.importSnippets(archive))
        XCTAssertEqual(try store.items(snippets: false), history)
        XCTAssertTrue(try store.snippetLibrary().groups.isEmpty)
        XCTAssertTrue(try store.items(snippets: true).isEmpty)
        let file = directory.appendingPathComponent("future.json")
        try Data(#"{"format":"puar.snippets","version":2}"#.utf8).write(to: file)
        XCTAssertThrowsError(try SnippetArchive.read(from: file)) { XCTAssertEqual($0 as? SnippetError, .unsupportedVersion) }
    }

    func testUpgradeFromVersionTwoPreservesTiedDatesAndHistory() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
        let old = UUID(), newer = UUID(), newest = UUID(), clip = UUID()
        try run("""
            CREATE TABLE clips(id TEXT PRIMARY KEY,kind TEXT NOT NULL,text TEXT NOT NULL,source TEXT NOT NULL,
                date REAL NOT NULL,name TEXT NOT NULL,category TEXT NOT NULL,png BLOB,thumbnail BLOB,imageHash TEXT);
            INSERT INTO clips(id,kind,text,source,date,name,category) VALUES
                ('\(old)','snippet','同日一','',1,'','旧组'),('\(newer)','snippet','同日二','',1,'','旧组'),
                ('\(newest)','snippet','最新','',2,'','旧组'),('\(clip)','history','历史','来源',3,'','');
            PRAGMA user_version=2;
            """, in: db)
        sqlite3_close(db)
        let store = ClipRepository(url: database)
        let lib = try store.snippetLibrary()
        XCTAssertEqual(lib.groups.map(\.name), ["旧组"])
        XCTAssertEqual(lib.items.map(\.id), [newest, newer, old])
        XCTAssertEqual(try store.items(snippets: false).map(\.id), [clip])
    }

    @MainActor func testQuickPickerFiltersByGroupAndHonorsHiddenClipyFlags() async throws {
        let store = ClipRepository(url: database)
        let work = try store.createSnippetGroup("工作"), hidden = try store.createSnippetGroup("隐藏组")
        let visible = try store.saveSnippet(text: "合成一", name: "样本一", group: "工作")
        let secret = try store.saveSnippet(text: "合成二", name: "样本二", group: "工作")
        try store.saveSnippet(text: "合成三", name: "样本三", group: "隐藏组")
        try store.setSnippetEnabled(false, id: secret, group: false)
        try store.setSnippetEnabled(false, id: hidden, group: true)
        let suite = "puar.snippets.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        let controller = ClipboardController(defaults: defaults, pasteboard: board, database: database)
        defer { controller.shutdown(); board.releaseGlobally(); defaults.removePersistentDomain(forName: suite) }
        await withCheckedContinuation { done in
            controller.changeSnippets({ _ in () }) { _ in done.resume() }
        }
        XCTAssertEqual(controller.rows(snippets: true, query: "样本", group: work).map(\.id), [visible, secret])
        XCTAssertEqual(controller.rows(snippets: true, query: "样本", quickAccess: true).map(\.id), [visible])
        XCTAssertTrue(controller.rows(snippets: true, query: "", group: hidden, quickAccess: true).isEmpty)
    }
}
