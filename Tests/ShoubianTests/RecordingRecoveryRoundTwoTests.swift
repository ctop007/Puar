import AppKit
import XCTest
@testable import Shoubian

final class RecordingRecoveryRoundTwoTests: XCTestCase {
    func testDiscardRemovesOnlyOwnedPiecesAndRejectsReplacedManifest() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let draft = RecordingDraft(id: UUID(), created: Date(), mode: .display, systemSound: true, microphone: false)
        try draft.create(in: root)
        let folder = draft.directory(in: root)
        let manifest = folder.appendingPathComponent("session.json")
        let piece = folder.appendingPathComponent("video-0.mov")
        let note = folder.appendingPathComponent("保留说明.txt")
        let alias = folder.appendingPathComponent("video-12.mov")
        let nested = folder.appendingPathComponent("system-8.mov")
        try Data("片段".utf8).write(to: piece)
        try Data("保留".utf8).write(to: note)
        try files.createSymbolicLink(at: alias, withDestinationURL: note)
        try files.createDirectory(at: nested, withIntermediateDirectories: false)
        let moved = folder.appendingPathComponent("manifest-original")
        try files.moveItem(at: manifest, to: moved)
        try files.createSymbolicLink(at: manifest, withDestinationURL: moved)
        XCTAssertTrue(RecordingDraft.recover(in: root).isEmpty)
        XCTAssertThrowsError(try draft.removeRecordingFiles(in: root))
        XCTAssertTrue(files.fileExists(atPath: piece.path))
        try files.removeItem(at: manifest)
        try files.moveItem(at: moved, to: manifest)
        try draft.removeRecordingFiles(in: root)
        XCTAssertFalse(files.fileExists(atPath: manifest.path))
        XCTAssertFalse(files.fileExists(atPath: piece.path))
        XCTAssertEqual(try Data(contentsOf: note), Data("保留".utf8))
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: alias.path), note.path)
        XCTAssertTrue(files.fileExists(atPath: nested.path))
    }

    @MainActor func testChangingFullScreenTargetRequiresNewRegionSelection() {
        let model = RecordingController()
        model.display = 170
        model.region = CGRect(x: 40, y: 20, width: 512, height: 288)
        model.mode = .display
        model.display = 171
        model.mode = .region
        XCTAssertNil(model.region, "切回选区仍会在另一块显示器按原坐标采集")
    }

    func testUnavailableExplicitInputRequiresReselection() {
        XCTAssertThrowsError(try RecordingInput.selectedMicrophone("shoubian-missing-" + UUID().uuidString)) {
            XCTAssertTrue($0.localizedDescription.contains("重新选择"))
        }
    }

    func testManifestWithoutMediaDoesNotOfferAnUnsaveableDraft() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let empty = RecordingDraft(id: UUID(), created: Date(), mode: .display, systemSound: false, microphone: false)
        try empty.create(in: root)
        let partial = RecordingDraft(id: UUID(), created: Date(), mode: .window, systemSound: false, microphone: false)
        try partial.create(in: root)
        try Data([0x01]).write(to: partial.directory(in: root).appendingPathComponent("video-0000000000000000.mov"))
        XCTAssertEqual(RecordingDraft.recover(in: root).map(\.id), [partial.id], "只写入 session.json 的录制无法导出")
        XCTAssertTrue(FileManager.default.fileExists(atPath: partial.directory(in: root).path))
    }

    func testUnrelatedFilesAndEmptyMediaDoNotAppearAsRecoverableDrafts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let draft = RecordingDraft(id: UUID(), created: Date(), mode: .audio, systemSound: false, microphone: true)
        try draft.create(in: root)
        let folder = draft.directory(in: root)
        let unrelated = folder.appendingPathComponent("notes.txt")
        try Data("keep".utf8).write(to: unrelated)
        try Data([1]).write(to: folder.appendingPathComponent(".DS_Store"))
        try Data([1]).write(to: folder.appendingPathComponent("mic--3.mov"))
        try Data().write(to: folder.appendingPathComponent("mic-0.mov"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("mic-1.mov"), withDestinationURL: unrelated)
        XCTAssertTrue(RecordingDraft.recover(in: root).isEmpty)
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("keep".utf8))
    }

    @MainActor func testChangingScopeCancelsWindowLookupAndDiscardsObsoleteFailure() async throws {
        let recorder = RecordingController()
        defer { recorder.shutdown() }
        recorder.mode = .window
        var complete: CheckedContinuation<Void, Never>?
        defer { complete?.resume() }
        recorder.loadWindows(ifPermitted: { true }) {
            await withCheckedContinuation { complete = $0 }
            throw RecordingProblem("旧的窗口请求失败")
        }
        let deadline = ContinuousClock.now + .seconds(2)
        while complete == nil && .now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(complete)
        XCTAssertTrue(recorder.working)
        recorder.mode = .display
        XCTAssertFalse(recorder.working)
        complete?.resume(); complete = nil
        try await Task.sleep(for: .milliseconds(10))
        XCTAssertNil(recorder.message)
    }

    @MainActor func testDisconnectedMicrophoneBlocksStartBeforeAnyPermissionAndHasExplicitFallback() {
        let recorder = RecordingController()
        defer { recorder.shutdown() }
        recorder.mode = .audio
        recorder.systemSound = false
        recorder.chooseMicrophone("missing-\(UUID())")
        XCTAssertTrue(recorder.selectedMicrophoneMissing)
        recorder.start()
        XCTAssertEqual(recorder.stage, .setup)
        XCTAssertNil(recorder.permission)
        XCTAssertTrue(recorder.message?.contains("重新选择") == true)
        recorder.chooseMicrophone("")
        XCTAssertFalse(recorder.selectedMicrophoneMissing)
        XCTAssertNil(recorder.message)
        recorder.permission = "mic"
        recorder.useAlternative()
        XCTAssertFalse(recorder.microphone)
        XCTAssertTrue(recorder.systemSound)
        XCTAssertNil(recorder.permission)
    }
}
