import AppKit
import FinderMenuKit
import XCTest

final class FinderAssistantTests: XCTestCase {
    private func folder() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testSelectionBackgroundAndMultiItemCopies() throws {
        let directory = try folder()
        let files = ["one file.txt", "两个.md"].map { directory.appendingPathComponent($0) }
        let items = try XCTUnwrap(FinderSelection(items: files, target: directory, isContainer: false))
        XCTAssertEqual(items.copiedText(paths: true), files.map(\.path).joined(separator: "\n"))
        XCTAssertEqual(items.copiedText(paths: false), "one file.txt\n两个.md")
        XCTAssertEqual(items.creationDirectory?.path, directory.path)
        let background = try XCTUnwrap(FinderSelection(items: files, target: directory, isContainer: true))
        XCTAssertEqual(background.urls, [directory])
        XCTAssertEqual(background.creationDirectory, directory)
        let selectedFolder = try XCTUnwrap(FinderSelection(items: [directory], target: nil, isContainer: false))
        XCTAssertEqual(selectedFolder.creationDirectory, directory)
        let scattered = FinderSelection(items: files + [try folder().appendingPathComponent("third")], target: nil, isContainer: false)
        XCTAssertNil(scattered?.creationDirectory)
        XCTAssertNil(FinderSelection(items: [], target: nil, isContainer: false))
    }

    func testConcurrentNewFilesKeepExistingContentsAndProduceValidTemplates() async throws {
        let directory = try folder()
        let existing = directory.appendingPathComponent("未命名.json")
        try Data("keep".utf8).write(to: existing)
        let files = try await withThrowingTaskGroup(of: URL.self) { group in
            for _ in 0..<6 { group.addTask { try FinderFileTemplate.json.create(in: directory) } }
            var files = [URL]()
            for try await url in group { files.append(url) }
            return files
        }
        XCTAssertEqual(Set(files.map(\.lastPathComponent)), Set((2...7).map { "未命名 \($0).json" }))
        XCTAssertEqual(try Data(contentsOf: existing), Data("keep".utf8))
        for file in files { XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: String]) }
        for type in FinderFileTemplate.allCases where type != .json {
            XCTAssertEqual(try type.create(in: directory).pathExtension, type.rawValue)
        }
    }

    func testRequestsAreSingleUseAndHonorLatestSettings() throws {
        let directory = try folder(), store = FinderStore(directory: directory)
        let selection = try XCTUnwrap(FinderSelection(items: [], target: directory, isContainer: true))
        let command = FinderRequest(command: .create(.markdown), selection: selection)
        var prefs = FinderPreferences(applications: [])
        try store.save(prefs)
        let url = try store.enqueue(command)
        XCTAssertFalse(url.absoluteString.contains(directory.path))
        let id = try XCTUnwrap(FinderStore.requestID(url))
        XCTAssertEqual(try store.take(id).selection, selection)
        XCTAssertThrowsError(try store.take(id))
        let next = try XCTUnwrap(FinderStore.requestID(try store.enqueue(command)))
        prefs.templates.remove(.markdown)
        try store.save(prefs)
        XCTAssertEqual(try FinderStore(directory: directory).preferences(), prefs)
        XCTAssertThrowsError(try store.take(next))
        XCTAssertNil(FinderStore.requestID(URL(fileURLWithPath: "/tmp/request")))
    }

    @MainActor func testFinderIconPixelsFollowAppearanceAfterBitmapTransfer() throws {
        _ = NSApplication.shared
        let file = try folder().appendingPathComponent("demo.mp4")
        let selection = try XCTUnwrap(FinderSelection(items: [file], target: nil, isContainer: false))
        for style in [NSAppearance.Name.darkAqua, .aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: style))
            let menu = FinderMenu.make(for: selection, preferences: FinderPreferences(applications: []),
                                       appearance: appearance) { title, _ in
                NSMenuItem(title: title, action: nil, keyEquivalent: "")
            }
            let items = try XCTUnwrap(menu).items
            XCTAssertEqual(items.count, 5)
            for item in items + items.flatMap({ $0.submenu?.items ?? [] }) {
                let icon = try XCTUnwrap(item.image, item.title)
                XCTAssertEqual(icon.size, NSSize(width: 16, height: 16))
                XCTAssertFalse(icon.isTemplate)
                // 模拟接收方只拿到像素，检查可见笔画以及透明背景。
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(icon.tiffRepresentation)))
                XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 0)
                var visible = 0
                var brightness: CGFloat = 0
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                              color.alphaComponent > 0.5 else { continue }
                        visible += 1
                        brightness += color.brightnessComponent
                    }
                }
                XCTAssertGreaterThan(visible, 0, item.title)
                let mean = brightness / CGFloat(max(visible, 1))
                if style == .darkAqua { XCTAssertGreaterThan(mean, 0.8, item.title) }
                else { XCTAssertLessThan(mean, 0.2, item.title) }
            }
        }
    }

    @MainActor func testPinnedApplicationsAndTogglesReachNativeMenu() throws {
        _ = NSApplication.shared
        let app = try XCTUnwrap(FinderApplication(url: URL(fileURLWithPath: "/System/Applications/TextEdit.app")))
        var prefs = FinderPreferences(applications: [app])
        let selection = try XCTUnwrap(FinderSelection(items: [], target: try folder(), isContainer: true))
        func menu() -> NSMenu? {
            FinderMenu.make(for: selection, preferences: prefs) { title, _ in
                NSMenuItem(title: title, action: nil, keyEquivalent: "")
            }
        }
        XCTAssertEqual(menu()?.items.prefix(3).map(\.title), ["拷贝路径", "复制文件名", "用 \(app.name) 打开"])
        prefs.applications[0].pinned = false
        prefs.copyNames = false
        prefs.templates = [.markdown]
        let modified = try XCTUnwrap(menu())
        XCTAssertNil(modified.item(withTitle: "复制文件名"))
        XCTAssertEqual(modified.item(withTitle: "新建文件")?.submenu?.items.map(\.title), ["Markdown (.md)"])
        XCTAssertEqual(modified.item(withTitle: "指定软件打开")?.submenu?.items.first?.title, "用 \(app.name) 打开")
        // 容器空白处右键不应显示「快传到手机」，选中文件右键时应显示。
        XCTAssertNil(modified.item(withTitle: "快传到手机"))
        let fileURL = try folder().appendingPathComponent("demo.mp4")
        let fileSelection = try XCTUnwrap(FinderSelection(items: [fileURL], target: nil, isContainer: false))
        let fileMenu = try XCTUnwrap(FinderMenu.make(for: fileSelection, preferences: prefs) { title, _ in
            NSMenuItem(title: title, action: nil, keyEquivalent: "")
        })
        XCTAssertNotNil(fileMenu.item(withTitle: "快传到手机"))
        prefs.sendToPhone = false
        let fileMenuWithoutTransfer = try XCTUnwrap(FinderMenu.make(for: fileSelection, preferences: prefs) { title, _ in
            NSMenuItem(title: title, action: nil, keyEquivalent: "")
        })
        XCTAssertNil(fileMenuWithoutTransfer.item(withTitle: "快传到手机"))
        prefs.enabled = false
        XCTAssertNil(menu())
    }

    func testMultiSelectionDeduplicatesAndJoinsPathsByNewline() throws {
        let directory = try folder()
        let first = directory.appendingPathComponent("分片上传文档.md")
        let second = directory.appendingPathComponent("分片上传配置.json")
        let third = directory.appendingPathComponent("notes 03.txt")
        let duplicatedFirst = URL(fileURLWithPath: first.path + "/.")
        let selection = try XCTUnwrap(FinderSelection(items: [first, second, duplicatedFirst, third], target: directory, isContainer: false))
        XCTAssertEqual(selection.urls, [first, second, third])
        XCTAssertEqual(
            selection.copiedText(paths: true),
            [first.path, second.path, third.path].joined(separator: "\n")
        )
        XCTAssertEqual(
            selection.copiedText(paths: false),
            "分片上传文档.md\n分片上传配置.json\nnotes 03.txt"
        )

        // 验证多选列表顺序不同时去重指纹一致，避免不同扩展实例返回顺序微小差异导致漏拦截。
        let reversed = try XCTUnwrap(FinderSelection(items: [third, first, second], target: directory, isContainer: false))
        XCTAssertEqual(selection.menuSignature(menuKind: 0), reversed.menuSignature(menuKind: 0))

        // 验证非容器选区可用实时多选列表更新，容器选区保持目录不变。
        let single = try XCTUnwrap(FinderSelection(items: [first], target: directory, isContainer: false))
        XCTAssertEqual(single.resolved(liveItems: [first, second]).copiedText(paths: true), "\(first.path)\n\(second.path)")
        XCTAssertEqual(single.resolved(liveItems: []).urls, [first])
        let container = try XCTUnwrap(FinderSelection(items: [], target: directory, isContainer: true))
        XCTAssertEqual(container.resolved(liveItems: [first, second]).urls, [directory])
    }

    func testMenuPresentationLeaseDeduplicatesConcurrentProcesses() throws {
        let directory = try folder()
        let store = FinderStore(directory: directory)
        let signature = "0|0|/tmp/a.md\0/tmp/b.json"

        // 首个扩展进程签发菜单成功，另一个异常并存进程在短窗口内针对同一选区的重复请求应被拦截。
        XCTAssertTrue(store.claimMenuPresentation(signature: signature, pid: 36689, now: 100.0, window: 0.6))
        XCTAssertFalse(store.claimMenuPresentation(signature: signature, pid: 36691, now: 100.05, window: 0.6))

        // 同一进程连续请求不应自我拦截；超过去重窗口或不同选区的其他进程（如打开/保存面板）应正常放行。
        XCTAssertTrue(store.claimMenuPresentation(signature: signature, pid: 36689, now: 100.1, window: 0.6))
        XCTAssertTrue(store.claimMenuPresentation(signature: "0|0|/tmp/other.txt", pid: 6121, now: 100.15, window: 0.6))
        XCTAssertTrue(store.claimMenuPresentation(signature: signature, pid: 36691, now: 100.8, window: 0.6))
    }
}
