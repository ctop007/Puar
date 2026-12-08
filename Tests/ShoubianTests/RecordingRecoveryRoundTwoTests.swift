import AppKit
import XCTest
@testable import Shoubian

final class RecordingRecoveryRoundTwoTests: XCTestCase {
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
}
