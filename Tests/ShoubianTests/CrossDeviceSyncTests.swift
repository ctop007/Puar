import AppKit
import CryptoKit
import Foundation
import XCTest
@testable import Shoubian

final class CrossDeviceSyncTests: XCTestCase {

    // MARK: - 跨端剪贴板配置、容量淘汰、类型过滤与常用片段同步测试

    @MainActor
    func testClipboardHubEnforcesMaxHistoryTypeFiltersAndSnippetSyncToggle() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ClipSync-" + UUID().uuidString)
        let suiteName = "ClipSyncSuite." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempRoot)
        }

        let hub = CrossDeviceClipboardHub(defaults: defaults, rootDirectory: tempRoot)
        hub.updateConfig {
            $0.enabled = true
            $0.maxHistoryCount = 5
            $0.syncText = true
            $0.syncImage = true
            $0.syncVideo = false
            $0.syncSnippets = false
        }

        // 未开启视频同步时，推送视频剪贴板应被拦截。
        let blockedVideo = SyncClipEntry(
            id: UUID(),
            origin: .phone,
            deviceName: "Xiaomi 15",
            kind: .video,
            text: "演示视频",
            mediaId: "demo_clip.mp4",
            mediaFileName: "demo_clip.mp4",
            mediaSize: 1024,
            mimeType: "video/mp4",
            thumbnailBase64: nil,
            createdAt: 1_735_000_001_000
        )
        if case .success = hub.receivePhoneEntry(blockedVideo, trustedDeviceName: "Xiaomi 15") {
            XCTFail("关闭视频同步开关时不应接收视频剪贴板条目")
        }

        // 连续推送 8 条文本，验证按最大历史数量（5 条）自动 FIFO 淘汰。
        for i in 1...8 {
            let entry = SyncClipEntry(
                id: UUID(),
                origin: .phone,
                deviceName: "iPhone 16 Pro",
                kind: .text,
                text: "手机文本记录 \(i)",
                mediaId: nil,
                mediaFileName: nil,
                mediaSize: nil,
                mimeType: "text/plain",
                thumbnailBase64: nil,
                createdAt: Int64(1_735_000_000_000 + i * 1000)
            )
            let result = hub.receivePhoneEntry(entry, trustedDeviceName: "iPhone 16 Pro")
            if case .failure(let err) = result {
                XCTFail("文本同步不应失败：\(err.message)")
            }
        }
        XCTAssertEqual(hub.phoneHistory.count, 5)
        XCTAssertEqual(hub.phoneHistory.first?.text, "手机文本记录 8")
        XCTAssertEqual(hub.phoneHistory.last?.text, "手机文本记录 4")

        // 验证复制手机剪贴板条目到电脑 Pasteboard。
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let newest = try XCTUnwrap(hub.phoneHistory.first)
        XCTAssertTrue(hub.copyPhoneEntryToSystemPasteboard(newest, pasteboard: board))
        XCTAssertEqual(board.string(forType: .string), "手机文本记录 8")

        // 验证常用片段按需同步开关：默认关闭时返回空，开启后返回分组与片段。
        let groupID = UUID()
        let library = SnippetLibrary(
            groups: [SnippetGroup(id: groupID, name: "快捷回复", enabled: true)],
            items: [ClipItem(id: UUID(), text: "收到，马上处理！", source: "", date: Date(),
                             name: "工作回复", group: "快捷回复", snippetEnabled: true, snippetGroupID: groupID)]
        )
        hub.updateMacSnapshot(history: [], imageLoader: nil, snippetLibrary: library)
        let stateWithoutSnippets = hub.stateResponse()
        XCTAssertTrue(stateWithoutSnippets.snippets.isEmpty)
        XCTAssertTrue(stateWithoutSnippets.snippetGroups.isEmpty)

        hub.updateConfig { $0.syncSnippets = true }
        let stateWithSnippets = hub.stateResponse()
        XCTAssertEqual(stateWithSnippets.snippetGroups.count, 1)
        XCTAssertEqual(stateWithSnippets.snippets.count, 1)
        XCTAssertEqual(stateWithSnippets.snippets.first?.text, "收到，马上处理！")
    }

    // MARK: - 待办与 Markdown 本地目录图床（NotesVault）双向同步与冲突零丢失测试

    func testNotesVaultBidirectionalSyncTombstoneAndConflictCopyProtection() throws {
        let vaultDir = FileManager.default.temporaryDirectory.appendingPathComponent("NotesVault-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let engine = NotesVaultSyncEngine(vaultDirectory: vaultDir)
        let sharedNoteID = UUID()
        let todoToDeleteID = UUID()

        var simulatedMacItems: [DeskItem] = [
            DeskItem(
                id: sharedNoteID,
                kind: .note,
                title: "跨端产品笔记",
                body: "电脑端在离线期间补充的段落\n\n![架构图](media/existing_pic.png)",
                created: Date(timeIntervalSince1970: 1_700_000_000),
                updated: Date(timeIntervalSince1970: 1_700_000_500),
                tags: ["架构"]
            ),
            DeskItem(
                id: todoToDeleteID,
                kind: .todo,
                title: "即将被手机端删除的待办",
                body: "",
                created: Date(timeIntervalSince1970: 1_700_000_000),
                updated: Date(timeIntervalSince1970: 1_700_000_100),
                priority: .high
            )
        ]

        engine.readLocalItems = { simulatedMacItems }
        engine.applySyncedChanges = { upserts, deletions in
            let deleteSet = Set(deletions)
            simulatedMacItems.removeAll { deleteSet.contains($0.id) }
            for item in upserts {
                if let idx = simulatedMacItems.firstIndex(where: { $0.id == item.id }) {
                    simulatedMacItems[idx] = item
                } else {
                    simulatedMacItems.append(item)
                }
            }
        }

        // 预先在服务端图床放入 existing_pic.png。
        engine.ensureDirectories()
        try Data("png-bytes".utf8).write(to: engine.mediaDirectory.appendingPathComponent("existing_pic.png"))

        // 手机自上次同步（since = 1_700_000_200_000 ms）以来：
        // 1) 也修改了同一篇笔记并插入了一个新视频 media/phone_demo.mp4（产生并发冲突）；
        // 2) 删除了 todoToDeleteID；
        // 3) 新建了一条手机待办。
        let phoneNewTodoID = UUID().uuidString.lowercased()
        let syncReq = SyncNotesRequest(
            since: 1_700_000_200_000,
            clientTime: 1_700_000_600_000,
            changes: [
                SyncDeskRecord(
                    id: sharedNoteID.uuidString.lowercased(),
                    kind: "note",
                    title: "跨端产品笔记",
                    body: "手机端在地铁上写的灵感\n\n![video](media/phone_demo.mp4)",
                    created: 1_700_000_000_000,
                    updated: 1_700_000_600_000,
                    deletedAt: nil,
                    completed: nil,
                    pinned: true,
                    scheduled: nil,
                    tags: ["架构", "移动"],
                    noteIDs: [],
                    priority: 0,
                    sortOrder: nil,
                    mediaRefs: [
                        SyncMediaMeta(path: "media/phone_demo.mp4", sha256: "abc123", size: 4096, mimeType: "video/mp4")
                    ]
                ),
                SyncDeskRecord(
                    id: todoToDeleteID.uuidString.lowercased(),
                    kind: "todo",
                    title: "即将被手机端删除的待办",
                    body: "",
                    created: 1_700_000_000_000,
                    updated: 1_700_000_100_000,
                    deletedAt: 1_700_000_550_000,
                    completed: nil,
                    pinned: false,
                    scheduled: nil,
                    tags: [],
                    noteIDs: [],
                    priority: 1,
                    sortOrder: nil,
                    mediaRefs: []
                ),
                SyncDeskRecord(
                    id: phoneNewTodoID,
                    kind: "todo",
                    title: "手机端新建待办",
                    body: "连上 Wi-Fi 自动同步",
                    created: 1_700_000_580_000,
                    updated: 1_700_000_580_000,
                    deletedAt: nil,
                    completed: nil,
                    pinned: false,
                    scheduled: nil,
                    tags: ["测试"],
                    noteIDs: [],
                    priority: 2,
                    sortOrder: nil,
                    mediaRefs: []
                )
            ]
        )

        let response = engine.handleSyncRequest(syncReq)
        XCTAssertTrue(response.ok)
        // 待删除的待办必须已从电脑端移除。
        XCTAssertFalse(simulatedMacItems.contains { $0.id == todoToDeleteID })
        // 手机新建的待办必须已落入电脑端。
        XCTAssertTrue(simulatedMacItems.contains { $0.id.uuidString.lowercased() == phoneNewTodoID })
        // 双端并发编辑同一篇笔记时：主记录更新为较新的手机端内容，同时电脑端版本自动生成「（同步冲突副本）」，零数据丢失！
        let mainNote = try XCTUnwrap(simulatedMacItems.first { $0.id == sharedNoteID })
        XCTAssertTrue(mainNote.body.contains("手机端在地铁上写的灵感"))
        let conflictNote = try XCTUnwrap(simulatedMacItems.first { $0.title.contains("同步冲突副本") })
        XCTAssertTrue(conflictNote.body.contains("电脑端在离线期间补充的段落"))

        // 检查图床缺失与可用媒体清单以及本地 .md 文件落盘。
        XCTAssertTrue(response.missingOnServerMedia.contains("media/phone_demo.mp4"))
        XCTAssertTrue(response.availableOnServerMedia.contains("media/existing_pic.png"))
        let mdMirror = engine.notesDirectory.appendingPathComponent("\(sharedNoteID.uuidString.lowercased()).md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: mdMirror.path))
    }

    // MARK: - 局域网 HTTP 服务端一次配对免密重连与流式图床媒体端到端测试

    @MainActor
    func testHTTPServerEndToEndPairingReconnectAndStreamingMediaSync() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TransferSyncE2E-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TransferStore(fileURL: tempDir.appendingPathComponent("transfer.json"))
        let controller = TransferController(store: store, enableDiscovery: false, loopbackOnly: true)
        controller.start()
        defer { controller.shutdown() }

        let startDeadline = ContinuousClock.now + .seconds(3)
        while !controller.running && ContinuousClock.now < startDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(controller.running)
        let baseURL = "http://127.0.0.1:\(controller.actualPort)"

        // 1. 首次授权配对，获取持久化 token。
        var pairReq = URLRequest(url: try XCTUnwrap(URL(string: "\(baseURL)/api/pair")))
        pairReq.httpMethod = "POST"
        pairReq.httpBody = try JSONEncoder().encode(TransferPairRequest(
            mode: "qr",
            qrCode: controller.qrPairCode,
            passcode: nil,
            clientId: "native-ios-device-001",
            clientName: "ctop 的 iPhone"
        ))
        let (pairData, pairResp) = try await URLSession.shared.data(for: pairReq)
        XCTAssertEqual((pairResp as? HTTPURLResponse)?.statusCode, 200)
        let pairJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: pairData) as? [String: Any])
        let token = try XCTUnwrap(pairJSON["token"] as? String)
        XCTAssertEqual(pairJSON["syncVersion"] as? Int, 2)

        // 2. 模拟重回同一局域网，仅凭持久化 token 免二次授权调用 /api/ping 自动重连。
        var pingReq = URLRequest(url: try XCTUnwrap(URL(string: "\(baseURL)/api/ping")))
        pingReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (pingData, pingResp) = try await URLSession.shared.data(for: pingReq)
        XCTAssertEqual((pingResp as? HTTPURLResponse)?.statusCode, 200)
        let pingJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: pingData) as? [String: Any])
        XCTAssertEqual(pingJSON["deviceId"] as? String, controller.deviceId)

        // 3. 测试剪贴板媒体流式上传与 Range 分段下载。
        let sampleMediaBytes = Data((0..<4096).map { UInt8($0 & 0xFF) })
        let sampleSHA = SHA256.hash(data: sampleMediaBytes).map { String(format: "%02x", $0) }.joined()
        let mediaName = "\(sampleSHA).mp4"

        var putMediaReq = URLRequest(url: try XCTUnwrap(URL(string: "\(baseURL)/api/sync/clipboard/media/\(mediaName)")))
        putMediaReq.httpMethod = "PUT"
        putMediaReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        putMediaReq.setValue(String(sampleMediaBytes.count), forHTTPHeaderField: "Content-Length")
        putMediaReq.setValue(sampleSHA, forHTTPHeaderField: "X-Content-SHA256")
        putMediaReq.httpBody = sampleMediaBytes
        let (_, putResp) = try await URLSession.shared.data(for: putMediaReq)
        XCTAssertEqual((putResp as? HTTPURLResponse)?.statusCode, 200)

        var rangeGetReq = URLRequest(url: try XCTUnwrap(URL(string: "\(baseURL)/api/sync/clipboard/media/\(mediaName)")))
        rangeGetReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        rangeGetReq.setValue("bytes=100-299", forHTTPHeaderField: "Range")
        let (sliceData, getResp) = try await URLSession.shared.data(for: rangeGetReq)
        XCTAssertEqual((getResp as? HTTPURLResponse)?.statusCode, 206)
        XCTAssertEqual(sliceData, sampleMediaBytes.subdata(in: 100..<300))
    }
}
