import AppKit
import FinderMenuKit
import XCTest
@testable import Shoubian

@MainActor
final class FinderSettingsTests: XCTestCase {
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeApplication(_ id: String, name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name + ".app", isDirectory: true)
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return url
    }

    func testAddingMovedApplicationUpdatesOriginalWithoutLosingItsPinnedState() throws {
        let folder = try root()
        let store = FinderStore(directory: folder)
        try store.save(FinderPreferences(applications: []))
        let model = FinderSettingsModel()
        let source = FinderSettingsSource(store: { store }, isEnabled: { true })
        model.reload(source)
        let identifier = "example." + UUID().uuidString
        let old = try makeApplication(identifier, name: "旧位置", in: folder)
        let new = try makeApplication(identifier, name: "新位置", in: folder)
        model.addApps([old, old])
        XCTAssertEqual(try store.preferences().applications.count, 1)
        XCTAssertTrue(model.change { $0.applications[0].pinned = false })
        model.addApps([old])
        XCTAssertTrue(model.notice?.contains("已在列表") == true)
        model.addApps([new])
        model.reload(source)
        let stored = try XCTUnwrap(model.preferences.applications.first)
        XCTAssertEqual(stored.url?.standardizedFileURL.path, new.standardizedFileURL.path)
        XCTAssertFalse(stored.pinned)
        XCTAssertEqual(model.preferences.applications.count, 1)
        model.addApps([folder])
        XCTAssertTrue(model.notice?.contains("无效") == true)
        XCTAssertEqual(model.preferences, try store.preferences())
    }

    func testAppMovesStayInMenuSectionAndRemovalCanBeUndone() throws {
        let folder = try root()
        let store = FinderStore(directory: folder)
        var apps = try ["写作", "预览", "整理"].map { name in
            try XCTUnwrap(FinderApplication(url: makeApplication("example." + UUID().uuidString, name: name, in: folder)))
        }
        apps[1].pinned = false
        try store.save(FinderPreferences(applications: apps))
        let model = FinderSettingsModel()
        model.reload(FinderSettingsSource(store: { store }, isEnabled: { true }))
        model.move(apps[0].id, by: -1)
        model.move(apps[1].id, by: 1)
        XCTAssertEqual(model.preferences.applications, apps)
        model.move(apps[2].id, by: -1)
        let expected = [apps[2], apps[1], apps[0]]
        XCTAssertEqual(try store.preferences().applications, expected)
        model.remove(apps[1].id)
        XCTAssertEqual(model.removed?.index, 1)
        var concurrent = try store.preferences()
        concurrent.newFile = false
        try store.save(concurrent)
        model.undoRemoval()
        model.undoRemoval()
        XCTAssertEqual(try store.preferences().applications, expected)
        XCTAssertFalse(model.preferences.newFile)
        XCTAssertNil(model.removed)
    }

    func testUnavailableStoreNeverWritesDefaultsAndCanBeRetried() throws {
        let folder = try root()
        let store = FinderStore(directory: folder)
        var prefs = FinderPreferences(applications: [])
        prefs.copyNames = false
        try store.save(prefs)
        let model = FinderSettingsModel()
        model.reload(FinderSettingsSource(store: { throw FinderIntegrationError.sharedFolder }, isEnabled: { false }))
        XCTAssertNotNil(model.error)
        XCTAssertFalse(model.change { $0.enabled = false })
        model.reload(FinderSettingsSource(store: { store }, isEnabled: { true }))
        XCTAssertNil(model.error)
        XCTAssertTrue(model.systemEnabled)
        XCTAssertEqual(model.preferences, prefs)
    }
}
