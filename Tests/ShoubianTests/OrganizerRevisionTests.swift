import AppKit
import SwiftUI
import Vision
import XCTest
@testable import Shoubian

final class OrganizerRevisionTests: XCTestCase {
    func testDeleteConfirmationKeepsRecordChangedWhileDialogWasOpen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("organizer.sqlite")
        let deleting = try OrganizerStore(url: url)
        let editing = try OrganizerStore(url: url)
        let original = DeskItem(kind: .todo, title: "检查样本袋")
        try deleting.save(original)
        var revision = original
        revision.body = "完成前补填编号"
        revision.updated = original.updated.addingTimeInterval(1)
        try editing.save(revision, replacing: original.updated)
        XCTAssertThrowsError(try deleting.remove(original)) { XCTAssertTrue($0 is DeskRevisionConflict) }
        XCTAssertEqual(try deleting.items(), [revision])
        try deleting.remove(revision)
        XCTAssertTrue(try editing.items().isEmpty)
    }

    @MainActor func testSecondEditorCannotReplaceNewerSavedNoteOrResurrectDeletedNote() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = folder.appendingPathComponent("organizer.sqlite")
        let first = OrganizerController(database: database)
        let second = OrganizerController(database: database)
        XCTAssertTrue(first.save(DeskItem(kind: .note, title: "交接记录", body: "原稿")))
        second.openStore()
        var revised = try XCTUnwrap(first.items.first)
        var stale = try XCTUnwrap(second.items.first)
        revised.body = "第一位编辑者已保存的内容"
        stale.body = "第二位编辑者仍在写的草稿"
        XCTAssertTrue(first.save(revised))
        XCTAssertFalse(second.save(stale), "旧编辑器不应覆盖刚保存的笔记")
        let disk = try OrganizerStore(url: database)
        XCTAssertEqual(try disk.items().first?.body, revised.body)
        try disk.remove(stale.id)
        XCTAssertFalse(second.save(stale), "已删除的笔记不应从旧编辑器复活")
        XCTAssertTrue(try disk.items().isEmpty)
    }

    @MainActor func testLongChineseNoteAtMinimumWindowSize() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let desk = OrganizerController(database: folder.appendingPathComponent("items.sqlite"))
        let title = String(repeating: "海岸线调查手记潮汐与候鸟，", count: 55)
        let note = DeskItem(kind: .note, title: title, body: "下一次观测定在上午九点。\n" + String(repeating: "记录路径 /合成样本/潮汐观测/秋季/\n", count: 30))
        XCTAssertTrue(desk.save(note))
        desk.section = "笔记"
        desk.selection = note.id
        let size = CGSize(width: 600, height: 352)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled,.closable,.resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: DeskView(model: desk).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = host
        window.setContentSize(size)
        for (file, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            window.appearance = NSAppearance(named: name)
            for _ in 0..<5 { host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); try await Task.sleep(for: .milliseconds(18)) }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            if let directory = ProcessInfo.processInfo.environment["SHOUBIAN_ORGANIZER_IMAGES"] {
                try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(file + ".png"))
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            try VNImageRequestHandler(cgImage: XCTUnwrap(rep.cgImage)).perform([request])
            let lines = request.results ?? []
            let start = try XCTUnwrap(lines.first { $0.topCandidates(1).first?.string.contains("下一次观测") == true })
            XCTAssertLessThan(1 - start.boundingBox.maxY, 0.4, "长标题让正文在小窗口中下移至内容区四成以下")
            print("\(file) 正文第一行距顶端占比 \(1 - start.boundingBox.maxY)")
        }
    }
}
