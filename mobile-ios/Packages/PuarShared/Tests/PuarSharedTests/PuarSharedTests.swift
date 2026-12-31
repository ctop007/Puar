import Foundation
import XCTest
@testable import PuarShared

/// Puar iOS 共享核心引擎全链路单元测试套件。
final class PuarSharedTests: XCTestCase {

    // MARK: - 一、局域网发现解析、一码通扫二维码与自动重连状态机

    func testUDPPacketAndBonjourTXTParsing() {
        let packetJSON = """
        {
          "type": "puar_drop_announce",
          "v": 1,
          "syncVersion": 2,
          "capabilities": ["transfer", "notes_sync", "clipboard_sync", "snippets_sync"],
          "deviceId": "4f8c2b10-abcd",
          "deviceName": "ctop 的 Mac mini",
          "host": "192.168.1.10",
          "hosts": ["192.168.1.10", "192.168.31.20"],
          "port": 52310,
          "requiresPasscode": true
        }
        """
        let fromUDP = DiscoveredComputer.fromUDPPacket(data: Data(packetJSON.utf8), senderIP: "192.168.1.10")
        XCTAssertNotNil(fromUDP)
        XCTAssertEqual(fromUDP?.deviceId, "4f8c2b10-abcd")
        XCTAssertEqual(fromUDP?.deviceName, "ctop 的 Mac mini")
        XCTAssertEqual(fromUDP?.hosts, ["192.168.1.10", "192.168.31.20"])
        XCTAssertEqual(fromUDP?.port, 52310)
        XCTAssertEqual(fromUDP?.requiresPasscode, true)

        let fromBonjour = DiscoveredComputer.fromBonjourTXT(
            txtDictionary: [
                "type": "puar_drop_announce",
                "v": "1",
                "sync": "2",
                "id": "4f8c2b10-abcd",
                "name": "ctop 的 MacBook Pro",
                "port": "52310",
                "hosts": "10.0.0.8,10.0.0.9",
                "locked": "0"
            ],
            resolvedHost: "10.0.0.8",
            resolvedPort: 52310,
            serviceName: "Puar 快传 · ctop 的 MacBook Pro"
        )
        XCTAssertNotNil(fromBonjour)
        XCTAssertEqual(fromBonjour?.requiresPasscode, false)
        XCTAssertEqual(fromBonjour?.hosts, ["10.0.0.8", "10.0.0.9"])
    }

    func testQrPairPayloadAndComputerAddressParsing() {
        let legacy = QrPairPayload.tryParse("puardrop://pair?v=1&id=dev-1&name=MacStudio&hosts=192.168.1.20,10.0.0.5&port=52310&code=abc123")
        XCTAssertNotNil(legacy)
        XCTAssertEqual(legacy?.deviceId, "dev-1")
        XCTAssertEqual(legacy?.hosts, ["192.168.1.20", "10.0.0.5"])
        XCTAssertEqual(legacy?.qrCode, "abc123")

        let web = QrPairPayload.tryParse("http://192.168.1.66:52310/?v=1&id=dev-2&name=Mac%20mini&hosts=192.168.1.66&port=52310&code=998877")
        XCTAssertNotNil(web)
        XCTAssertEqual(web?.deviceId, "dev-2")
        XCTAssertEqual(web?.deviceName, "Mac mini")
        XCTAssertEqual(web?.hosts, ["192.168.1.66"])

        XCTAssertNil(QrPairPayload.tryParse("https://apple.com"))
        XCTAssertEqual(ComputerAddress.tryParse("192.168.1.12"), ComputerAddress(host: "192.168.1.12", port: 52310))
        XCTAssertEqual(ComputerAddress.tryParse("http://192.168.1.12:53000"), ComputerAddress(host: "192.168.1.12", port: 53000))
    }

    func testAutoReconnectStateMachineWithIPDriftAnd401Revocation() async {
        actor CounterBox {
            var syncCount = 0
            var lastSaved: PairedComputer?
            func recordSync() { syncCount += 1 }
            func save(_ comp: PairedComputer) { lastSaved = comp }
        }
        let box = CounterBox()

        struct FakeProbeGateway: ComputerProbeGateway {
            let mode: String
            func fetchInfo(host: String, port: UInt16) async throws -> ComputerPublicInfo {
                if host == "192.168.1.10" {
                    return ComputerPublicInfo(deviceId: "stranger-mac", deviceName: "他人电脑", requiresPasscode: true)
                }
                if host == "192.168.1.88" {
                    return ComputerPublicInfo(deviceId: "target-mac", deviceName: "ctop 的 Mac", requiresPasscode: true)
                }
                throw PuarApiError("不可达", connectionLost: true)
            }

            func ping(host: String, port: UInt16, token: String) async throws -> PingResult {
                if mode == "revoked" {
                    throw PuarApiError("凭证已移除", statusCode: 401)
                }
                if host == "192.168.1.88" && token == "valid-token" {
                    return PingResult(deviceId: "target-mac", deviceName: "ctop 的 Mac", clientName: "iPhone 17", saveDirName: "Downloads", canRename: true)
                }
                throw PuarApiError("未授权", statusCode: 401)
            }
        }

        let actorMachine = AutoReconnectActor(
            gateway: FakeProbeGateway(mode: "normal"),
            onPersistPaired: { await box.save($0) },
            onAutoConnected: { _, _, _ in await box.recordSync() },
            clockMillis: { 1_735_440_000_000 }
        )

        let saved = PairedComputer(
            deviceId: "target-mac",
            deviceName: "ctop 的 Mac",
            token: "valid-token",
            lastHosts: ["192.168.1.10"],
            port: 52310
        )
        await actorMachine.bindPairedComputer(saved)

        // 旧 IP 指向陌生设备时拒绝误连
        let firstOk = await actorMachine.attemptReconnect()
        XCTAssertFalse(firstOk)
        let countBefore = await box.syncCount
        XCTAssertEqual(countBefore, 0)

        // 局域网广播新 IP 192.168.1.88，自动无感重连并触发双向同步
        let discovered = DiscoveredComputer(
            deviceId: "target-mac",
            deviceName: "ctop 的 Mac",
            host: "192.168.1.88",
            hosts: ["192.168.1.88"],
            port: 52310,
            requiresPasscode: true
        )
        let reconnected = await actorMachine.onDiscoveredComputers([discovered])
        XCTAssertTrue(reconnected)
        let state = await actorMachine.currentState
        if case let .connected(_, activeHost, _) = state {
            XCTAssertEqual(activeHost, "192.168.1.88")
        } else {
            XCTFail("期望进入 connected 状态")
        }
        let countAfter = await box.syncCount
        XCTAssertEqual(countAfter, 1)
        let persisted = await box.lastSaved
        XCTAssertEqual(persisted?.primaryHost, "192.168.1.88")

        // 验证 401 未授权吊销状态
        let revokedMachine = AutoReconnectActor(gateway: FakeProbeGateway(mode: "revoked"))
        await revokedMachine.bindPairedComputer(
            PairedComputer(deviceId: "target-mac", deviceName: "Mac", token: "old", lastHosts: ["192.168.1.88"], port: 52310)
        )
        let okRevoked = await revokedMachine.attemptReconnect()
        XCTAssertFalse(okRevoked)
        if case .authRevoked = await revokedMachine.currentState {
            // 符合预期
        } else {
            XCTFail("期望进入 authRevoked 状态")
        }
    }

    func testConnectedStateDoesNotFlapToVerifyingOnRepeatedUDPBroadcasts() async {
        actor TransitionRecorder {
            var states: [PuarConnectionState] = []
            var fetchInfoCount = 0
            var pingCount = 0
            func record(_ state: PuarConnectionState) { states.append(state) }
            func incInfo() { fetchInfoCount += 1 }
            func incPing() { pingCount += 1 }
        }
        let recorder = TransitionRecorder()

        struct CountingGateway: ComputerProbeGateway {
            let recorder: TransitionRecorder
            func fetchInfo(host: String, port: UInt16) async throws -> ComputerPublicInfo {
                await recorder.incInfo()
                return ComputerPublicInfo(deviceId: "mac-stable", deviceName: "MacBook Pro", requiresPasscode: true)
            }
            func ping(host: String, port: UInt16, token: String) async throws -> PingResult {
                await recorder.incPing()
                return PingResult(deviceId: "mac-stable", deviceName: "MacBook Pro", clientName: "iPhone", saveDirName: "Downloads", canRename: true)
            }
        }

        let machine = AutoReconnectActor(
            gateway: CountingGateway(recorder: recorder),
            onStateChange: { await recorder.record($0) }
        )
        let saved = PairedComputer(
            deviceId: "mac-stable",
            deviceName: "MacBook Pro",
            token: "tok-stable",
            lastHosts: ["192.168.1.20"],
            port: 52310
        )
        await machine.bindPairedComputer(saved, markConnectedHost: "192.168.1.20")

        let broadcast = DiscoveredComputer(
            deviceId: "mac-stable",
            deviceName: "MacBook Pro",
            host: "192.168.1.20",
            hosts: ["192.168.1.20"],
            port: 52310,
            requiresPasscode: true
        )
        // 连续收到多次周期性 UDP 广播，不应退回 verifying，也不应触发重复 HTTP 探测
        for _ in 0..<5 {
            let ok = await machine.onDiscoveredComputers([broadcast])
            XCTAssertTrue(ok)
        }
        let states = await recorder.states
        let infoCalls = await recorder.fetchInfoCount
        let pingCalls = await recorder.pingCount
        XCTAssertEqual(states.count, 1)
        if case .connected = states[0] {
            // 仅保持单次 connected 状态，无任何跳动
        } else {
            XCTFail("期望仅保持 connected 状态")
        }
        XCTAssertEqual(infoCalls, 0)
        XCTAssertEqual(pingCalls, 0)
    }

    // MARK: - 二、NotesVault 本地目录图床、Markdown 解析与 LWW 冲突副本合并

    func testNotesVaultMediaImportAndConflictFreeLWWMerge() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("puar_ios_vault_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let vault = NotesVaultStorage(vaultRootURL: tempDir)
        let imgRes = try vault.importMediaData(Data("fake-png-bytes".utf8), fileExtension: "png", altLabel: "草图", isVideo: false)
        let vidSource = tempDir.appendingPathComponent("raw_capture.mov")
        try Data("fake-mov-video-stream".utf8).write(to: vidSource)
        let vidRes = try vault.importMediaFile(from: vidSource, altLabel: "录屏", isVideo: true)

        XCTAssertTrue(imgRes.markdown.hasPrefix("![草图](media/"))
        XCTAssertTrue(vidRes.markdown.hasPrefix("![video](media/"))
        XCTAssertTrue(vault.hasMediaFile(imgRes.ref.fileName))
        XCTAssertTrue(vault.hasMediaFile(vidRes.ref.fileName))

        let body = """
        # 灵感方案
        
        正文段落 #设计 #iOS
        
        \(imgRes.markdown)
        
        \(vidRes.markdown)
        
        ![危险穿越](media/../../secret.txt)
        """
        let refs = MarkdownMediaParser.extractMediaRefs(from: body, mediaDirURL: vault.mediaDirURL)
        XCTAssertEqual(refs.count, 2)
        let tags = MarkdownMediaParser.extractInlineTags(from: body, existingTags: ["置顶"])
        XCTAssertEqual(tags, ["置顶", "设计", "iOS"])

        let note = SyncDeskRecord(
            id: "note-1",
            kind: SyncDeskRecord.kindNote,
            title: "跨端设计笔记",
            body: body,
            created: 1_000,
            updated: 2_000,
            pinned: true,
            tags: tags,
            mediaRefs: refs
        )
        vault.writeRecordMarkdown(note)
        let scanned = vault.scanAllMarkdownRecords()
        XCTAssertEqual(scanned.count, 1)
        XCTAssertEqual(scanned.first?.title, "跨端设计笔记")

        // 验证双端同一同步周期并发修改正文时的冲突副本零丢失保护
        let localEdited = SyncDeskRecord(id: "n-shared", kind: "note", title: "周报", body: "手机离线写的总结 A", created: 500, updated: 2_200)
        let remoteEdited = SyncDeskRecord(id: "n-shared", kind: "note", title: "周报", body: "电脑同时写的总结 B\n\n![图](media/112233.png)", created: 500, updated: 2_600)

        let outcome = NotesMergeEngine.merge(
            localRecords: [localEdited],
            remoteChanges: [remoteEdited],
            sinceMillis: 1_500,
            nowMillis: 3_000,
            makeUUID: { "conflict-uuid-99" }
        )
        XCTAssertEqual(outcome.generatedConflictCopies.count, 1)
        XCTAssertEqual(outcome.generatedConflictCopies.first?.title, "周报（同步冲突副本）")
        XCTAssertEqual(outcome.generatedConflictCopies.first?.body, "手机离线写的总结 A")
        let primary = outcome.mergedAllRecords.first(where: { $0.id == "n-shared" })
        XCTAssertTrue(primary?.body.contains("总结 B") == true)
        XCTAssertTrue(outcome.requiredMediaFileNames.contains("112233.png"))
    }

    // MARK: - 三、剪贴板容量裁剪、类型过滤、孤立媒体回收与 App Group 共享存储

    func testClipboardPolicyTrimAndSharedAppGroupSnapshot() {
        let entries = [
            SyncClipEntry(id: "1", origin: "phone", deviceName: "iPhone", kind: "image", mediaId: "evicted_only.jpg", createdAt: 100),
            SyncClipEntry(id: "2", origin: "phone", deviceName: "iPhone", kind: "image", mediaId: "shared_mac.jpg", createdAt: 200),
            SyncClipEntry(id: "3", origin: "phone", deviceName: "iPhone", kind: "video", mediaId: "vid.mp4", createdAt: 300),
            SyncClipEntry(id: "4", origin: "phone", deviceName: "iPhone", kind: "text", text: "最新复制文字", createdAt: 400)
        ]
        let config = ClipboardSyncConfig(enabled: true, maxHistoryCount: 2, syncText: true, syncImage: true, syncVideo: false, syncSnippets: false)

        let typeFiltered = ClipboardPolicyEngine.filterBySyncTypes(entries: entries, config: config)
        XCTAssertEqual(typeFiltered.map(\.id), ["1", "2", "4"])

        let macEntries = [
            SyncClipEntry(id: "m1", origin: "mac", deviceName: "Mac", kind: "image", mediaId: "shared_mac.jpg", createdAt: 350)
        ]
        let trim = ClipboardPolicyEngine.trimHistoryAndFindOrphanMedia(
            candidates: typeFiltered,
            maxHistoryCount: config.normalizedMaxCount,
            otherRetainedEntries: macEntries,
            previousMediaIdsOnDisk: ["disk_leftover.png"]
        )
        XCTAssertEqual(trim.retainedEntries.map(\.id), ["4", "2"])
        XCTAssertEqual(trim.evictedEntryIds, ["1"])
        XCTAssertTrue(trim.orphanMediaIds.contains("evicted_only.jpg"))
        XCTAssertTrue(trim.orphanMediaIds.contains("disk_leftover.png"))
        XCTAssertFalse(trim.orphanMediaIds.contains("shared_mac.jpg"))

        let snippetsResolved = ClipboardPolicyEngine.resolveSyncedSnippets(
            config: config,
            groups: [SyncSnippetGroup(id: "g1", name: "常用")],
            snippets: [SyncSnippet(id: "s1", groupId: "g1", groupName: "常用", name: "邮箱", text: "hi@puar.app")]
        )
        XCTAssertTrue(snippetsResolved.groups.isEmpty)
        XCTAssertTrue(snippetsResolved.snippets.isEmpty)

        // 验证 App Group 跨扩展共享存储读写
        let tempContainer = FileManager.default.temporaryDirectory.appendingPathComponent("puar_appgroup_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempContainer) }
        let sharedStore = SharedAppGroupStorage(customRootURL: tempContainer)
        sharedStore.saveClipboardSnapshot(
            SharedClipboardSnapshot(config: config, macItems: macEntries, phoneItems: trim.retainedEntries, updatedAtMillis: 999)
        )
        let loaded = sharedStore.loadClipboardSnapshot()
        XCTAssertEqual(loaded.macItems.count, 1)
        XCTAssertEqual(loaded.phoneItems.count, 2)
    }

    // MARK: - 四、流式文件上传下载协议解析与 URLSession 拦截端到端测试

    func testStreamingUploadAndOutboxDownloadViaMockURLProtocol() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("puar_stream_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourcePayload = Data((0..<(128 * 1024)).map { UInt8($0 % 251) })
        let uploadSourceURL = tempDir.appendingPathComponent("原画录屏 4K.mp4")
        try sourcePayload.write(to: uploadSourceURL)

        MockTransferURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            switch (request.httpMethod ?? "GET", path) {
            case ("GET", "/api/upload/receipt"):
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ios-tok")
                XCTAssertNotNil(request.value(forHTTPHeaderField: "X-Upload-Request-Id"))
                return (200, Data(#"{"ok":true,"received":false}"#.utf8))

            case ("POST", "/api/upload"):
                let receivedData = Self.readBodyStreamOrData(from: request)
                XCTAssertEqual(receivedData.count, sourcePayload.count)
                XCTAssertEqual(receivedData, sourcePayload)
                let resp = #"{"ok":true,"id":"up-1","fileName":"原画录屏 4K.mp4","size":\#(receivedData.count)}"#
                return (200, Data(resp.utf8))

            case ("GET", "/api/outbox"):
                let resp = """
                {
                  "ok": true,
                  "items": [
                    {"id": "out-88", "fileName": "海报设计.png", "size": \(sourcePayload.count), "status": "waiting", "sentBytes": 0, "createdAt": 1735440000000, "mimeType": "image/png"}
                  ]
                }
                """
                return (200, Data(resp.utf8))

            case ("GET", "/api/outbox/download/out-88"):
                return (200, sourcePayload)

            case ("POST", "/api/outbox/ack"):
                return (200, Data(#"{"ok":true}"#.utf8))

            default:
                return (404, Data(#"{"ok":false,"error":"未找到路由"}"#.utf8))
            }
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockTransferURLProtocol.self]
        let client = PuarApiClient(configuration: config)

        let receipt = try await client.checkUploadReceipt(
            host: "127.0.0.1",
            port: 52310,
            token: "ios-tok",
            requestId: "req-001",
            fileName: "原画录屏 4K.mp4",
            expectedBytes: Int64(sourcePayload.count)
        )
        XCTAssertFalse(receipt.received)

        let uploaded = try await client.uploadFileStream(
            host: "127.0.0.1",
            port: 52310,
            token: "ios-tok",
            requestId: "req-001",
            fileURL: uploadSourceURL,
            fileName: "原画录屏 4K.mp4",
            clientName: "iPhone 17 Pro"
        )
        XCTAssertEqual(uploaded.id, "up-1")
        XCTAssertEqual(uploaded.size, Int64(sourcePayload.count))

        let outbox = try await client.fetchOutbox(host: "127.0.0.1", port: 52310, token: "ios-tok")
        XCTAssertEqual(outbox.count, 1)
        XCTAssertTrue(outbox[0].isImage)

        let downloadDest = tempDir.appendingPathComponent("downloaded_poster.png")
        _ = try await client.downloadOutboxFileStream(
            host: "127.0.0.1",
            port: 52310,
            token: "ios-tok",
            itemId: "out-88",
            destinationURL: downloadDest
        )
        try await client.ackOutboxItem(host: "127.0.0.1", port: 52310, token: "ios-tok", itemId: "out-88")

        let downloadedBytes = try Data(contentsOf: downloadDest)
        XCTAssertEqual(downloadedBytes, sourcePayload)
    }

    private static func readBodyStreamOrData(from request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var output = Data()
        let bufferSize = 32 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            output.append(buffer, count: read)
        }
        return output
    }
}

/// 用于测试流式上传与下载的模拟 HTTP 协议拦截器。
private final class MockTransferURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let (status, data) = handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Length": "\(data.count)"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
