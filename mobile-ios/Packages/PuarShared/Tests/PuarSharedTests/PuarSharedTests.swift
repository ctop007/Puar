import Foundation
import XCTest
@testable import PuarShared

/// Puar iOS 共享核心引擎全链路单元测试套件。
final class PuarSharedTests: XCTestCase {

    // ─── 一、局域网发现解析、一码通扫二维码与自动重连状态机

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

    func testConnectedStabilityWithoutVerifyingFlickerOnFrequentBroadcastsAndSingleJitter() async {
        actor ProbeStubState {
            var nowMillis: Int64 = 1_735_440_000_000
            var pingCalls = 0
            var shouldFail = false
            var observedStates: [PuarConnectionState] = []

            func advance(_ delta: Int64) { nowMillis += delta }
            func setFail(_ fail: Bool) { shouldFail = fail }
            func recordState(_ st: PuarConnectionState) { observedStates.append(st) }
            func recordPing() -> Bool {
                pingCalls += 1
                return shouldFail
            }
        }

        let stub = ProbeStubState()

        struct StableGateway: ComputerProbeGateway {
            let stub: ProbeStubState
            func fetchInfo(host: String, port: UInt16) async throws -> ComputerPublicInfo {
                if await stub.shouldFail {
                    throw PuarApiError("瞬时抖动", connectionLost: true)
                }
                return ComputerPublicInfo(deviceId: "mac-stable", deviceName: "ctop MacBook Pro", requiresPasscode: true)
            }

            func ping(host: String, port: UInt16, token: String) async throws -> PingResult {
                let fail = await stub.recordPing()
                if fail {
                    throw PuarApiError("瞬时抖动", connectionLost: true)
                }
                return PingResult(
                    deviceId: "mac-stable",
                    deviceName: "ctop MacBook Pro",
                    clientName: "iPhone",
                    saveDirName: "Downloads",
                    canRename: true
                )
            }
        }

        let clockBox = UnsafeSendableClock(initial: 1_735_440_000_000)
        let machine = AutoReconnectActor(
            gateway: StableGateway(stub: stub),
            onStateChange: { newState in await stub.recordState(newState) },
            clockMillis: { clockBox.now() },
            keepAliveCooldownMillis: 15_000,
            disconnectFailureThreshold: 2
        )

        let paired = PairedComputer(
            deviceId: "mac-stable",
            deviceName: "ctop MacBook Pro",
            token: "tok-ios",
            lastHosts: ["192.168.3.5"],
            port: 52310
        )
        await machine.bindPairedComputer(paired, markConnectedHost: "192.168.3.5")

        let broadcast = DiscoveredComputer(
            deviceId: "mac-stable",
            deviceName: "ctop MacBook Pro",
            host: "192.168.3.5",
            hosts: ["192.168.3.5"],
            port: 52310,
            requiresPasscode: true
        )

        // 1. 冷却窗口（15 秒）内收到广播：不发 HTTP ping，更绝不切入 verifying
        clockBox.advance(3_000)
        let keepOk1 = await machine.onDiscoveredComputers([broadcast])
        XCTAssertTrue(keepOk1)
        let pings1 = await stub.pingCalls
        XCTAssertEqual(pings1, 0)

        // 2. 冷却期过后收到广播：后台静默 ping 1 次，状态依旧无任何跳变
        clockBox.advance(16_000)
        let keepOk2 = await machine.onDiscoveredComputers([broadcast])
        XCTAssertTrue(keepOk2)
        let pings2 = await stub.pingCalls
        XCTAssertEqual(pings2, 1)

        // 确认全程从未发出过任何 .verifying 闪烁状态
        let historyAfterBroadcasts = await stub.observedStates
        let hadVerifying = historyAfterBroadcasts.contains { state in
            if case .verifying = state { return true }
            return false
        }
        XCTAssertFalse(hadVerifying, "已连接状态收到广播绝不允许闪烁到 verifying")

        // 3. 偶发第 1 次网络异常：保持 connected 容错不掉线
        await stub.setFail(true)
        await machine.reportTransientNetworkError(reason: "单次请求波动")
        if case .connected = await machine.currentState {
            // 符合预期
        } else {
            XCTFail("单次瞬时网络波动不应导致状态栏立即掉线跳变")
        }

        // 4. 连续第 2 次确认不可达后才平滑切换至 searching
        await machine.reportTransientNetworkError(reason: "第二次核验失败")
        if case .searching = await machine.currentState {
            // 符合预期
        } else {
            XCTFail("连续核验失败后应平滑退回 searching")
        }
    }

    // ─── 二、NotesVault 本地目录图床、Markdown 解析与 LWW 冲突副本合并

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

    // ─── 三、剪贴板容量裁剪、类型过滤、孤立媒体回收与 App Group 共享存储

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

    // ─── 四、流式文件上传下载协议解析与 URLSession 拦截端到端测试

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

    // ─── 五、剪贴板色值与智能语义分类、Markdown 纯净摘要与复选框交互、6 套主题色持久化

    func testClipColorSwatchParserAndContentClassifier() {
        // 1. 验证 #RGB / #RGBA / #RRGGBB / #RRGGBBAA / rgb(...) / rgba(...) 解析精度
        let shortHex = ClipColorSwatchValue.parse(" #0F8 ")
        XCTAssertEqual(shortHex?.red, 0)
        XCTAssertEqual(shortHex?.green, 255)
        XCTAssertEqual(shortHex?.blue, 136)
        XCTAssertEqual(shortHex?.alpha, 1.0)
        XCTAssertEqual(shortHex?.hexString, "#00FF88")
        XCTAssertEqual(shortHex?.rgbString, "RGB(0, 255, 136)")

        let shortHexAlpha = ClipColorSwatchValue.parse("#F808")
        XCTAssertNotNil(shortHexAlpha)
        XCTAssertEqual(shortHexAlpha?.red, 255)
        XCTAssertEqual(shortHexAlpha?.green, 136)
        XCTAssertEqual(shortHexAlpha?.blue, 0)
        XCTAssertEqual(shortHexAlpha?.hexString, "#FF880088")
        XCTAssertEqual(shortHexAlpha?.alpha ?? 0, Double(0x88) / 255.0, accuracy: 0.0001)

        let fullHex = ClipColorSwatchValue.parse("#0b8762")
        XCTAssertEqual(fullHex?.red, 11)
        XCTAssertEqual(fullHex?.green, 135)
        XCTAssertEqual(fullHex?.blue, 98)
        XCTAssertEqual(fullHex?.hexString, "#0B8762")
        XCTAssertEqual(fullHex?.rgbString, "RGB(11, 135, 98)")

        let fullHexAlpha = ClipColorSwatchValue.parse("#2563B880")
        XCTAssertNotNil(fullHexAlpha)
        XCTAssertEqual(fullHexAlpha?.red, 37)
        XCTAssertEqual(fullHexAlpha?.green, 99)
        XCTAssertEqual(fullHexAlpha?.blue, 184)
        XCTAssertEqual(fullHexAlpha?.hexString, "#2563B880")
        XCTAssertEqual(fullHexAlpha?.alpha ?? 0, 128.0 / 255.0, accuracy: 0.0001)

        let rgbFunc = ClipColorSwatchValue.parse("rgb(11, 135, 98)")
        XCTAssertEqual(rgbFunc?.red, 11)
        XCTAssertEqual(rgbFunc?.green, 135)
        XCTAssertEqual(rgbFunc?.blue, 98)
        XCTAssertEqual(rgbFunc?.alpha, 1.0)
        XCTAssertEqual(rgbFunc?.hexString, "#0B8762")
        XCTAssertEqual(rgbFunc?.rgbString, "RGB(11, 135, 98)")

        let rgbaFunc = ClipColorSwatchValue.parse("rgba(255, 120, 0, 0.5)")
        XCTAssertNotNil(rgbaFunc)
        XCTAssertEqual(rgbaFunc?.red, 255)
        XCTAssertEqual(rgbaFunc?.green, 120)
        XCTAssertEqual(rgbaFunc?.blue, 0)
        XCTAssertEqual(rgbaFunc?.alpha ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(rgbaFunc?.hexString, "#FF780080")
        XCTAssertEqual(rgbaFunc?.rgbString, "RGBA(255, 120, 0, 0.5)")

        // 2. 验证非法色值严格拒绝
        let invalidInputs = [
            "",
            "#12",
            "#12345",
            "#1234567",
            "#GGGGGG",
            "rgb(256, 0, 0)",
            "rgb(-1, 20, 30)",
            "rgb(10, 20)",
            "rgba(10, 20, 30)",
            "rgba(10, 20, 30, 1.5)",
            "rgba(10, 20, 30, +0.5)",
            "rgba(10, 20, 30, 0.)"
        ]
        for bad in invalidInputs {
            XCTAssertNil(ClipColorSwatchValue.parse(bad), "应当拒绝非法色值输入：\(bad)")
        }

        // 3. 验证 ClipContentClassifier 智能语义分类
        let colorEntry = SyncClipEntry(origin: "mac", deviceName: "Mac", kind: "text", text: "#0B8762", createdAt: 10)
        if case let .color(swatch) = ClipContentClassifier.classify(colorEntry) {
            XCTAssertEqual(swatch.hexString, "#0B8762")
        } else {
            XCTFail("期望识别为颜色条目")
        }

        let linkEntry = SyncClipEntry(
            origin: "mac",
            deviceName: "Mac",
            kind: "text",
            text: "https://www.developer.apple.com/documentation/swiftui",
            createdAt: 20
        )
        let classifiedLink = ClipContentClassifier.classify(linkEntry)
        if case let .link(url, domain) = classifiedLink {
            XCTAssertEqual(domain, "developer.apple.com")
            XCTAssertEqual(url.absoluteString, "https://www.developer.apple.com/documentation/swiftui")
            XCTAssertEqual(classifiedLink.badgeTitle, "链接")
        } else {
            XCTFail("期望识别为 HTTPS 链接并提取无 www 域名")
        }

        let imageEntry = SyncClipEntry(origin: "mac", deviceName: "Mac", kind: "image", mediaId: "shot.png", createdAt: 30)
        XCTAssertEqual(ClipContentClassifier.classify(imageEntry), .image)

        let videoEntry = SyncClipEntry(origin: "phone", deviceName: "iPhone", kind: "video", mediaId: "clip.mp4", createdAt: 40)
        XCTAssertEqual(ClipContentClassifier.classify(videoEntry), .video)

        let plainEntry = SyncClipEntry(
            origin: "phone",
            deviceName: "iPhone",
            kind: "text",
            text: "请访问 https://puar.app 查看完整文档",
            createdAt: 50
        )
        XCTAssertEqual(ClipContentClassifier.classify(plainEntry), .text)
    }

    func testMarkdownPlainTextExcerptAndInteractiveTaskToggle() {
        // 1. 验证 plainTextExcerpt 彻底剥离标题井号、加粗、反引号、图床语法与任务框标记
        let complexMarkdown = """
        # 季度跨端架构规划

        > 保持温润原生质感

        支持 **智能剪贴板** 与 `PuarKeyboardExtension` 无感互通，详见 [技术规范](https://puar.app/spec)。
        ![架构示意图](media/998877aabbcc.png)
        - [ ] 完成单元测试验收

        #架构 #iOS原生
        """
        let excerpt = MarkdownMediaParser.plainTextExcerpt(from: complexMarkdown, maxLength: 200)
        XCTAssertTrue(excerpt.contains("季度跨端架构规划"))
        XCTAssertTrue(excerpt.contains("保持温润原生质感"))
        XCTAssertTrue(excerpt.contains("智能剪贴板"))
        XCTAssertTrue(excerpt.contains("PuarKeyboardExtension"))
        XCTAssertTrue(excerpt.contains("技术规范"))
        XCTAssertTrue(excerpt.contains("完成单元测试验收"))
        XCTAssertFalse(excerpt.contains("#"), "摘要中不应残留裸露的 # 号")
        XCTAssertFalse(excerpt.contains("**"), "摘要中不应残留裸露的 ** 标记")
        XCTAssertFalse(excerpt.contains("`"), "摘要中不应残留反引号")
        XCTAssertFalse(excerpt.contains("media/"), "摘要中不应泄漏图床相对路径")
        XCTAssertFalse(excerpt.contains("- [ ]"), "摘要中不应残留未剥离的任务框前缀")

        let truncated = MarkdownMediaParser.plainTextExcerpt(from: complexMarkdown, maxLength: 14)
        XCTAssertTrue(truncated.hasSuffix("…"))

        // 2. 验证 toggleTaskItem 自动跳过代码块内的伪任务列表并精准反转目标序号
        let taskDoc = """
        # 发布核对清单

        ```markdown
        - [ ] 代码块内的示例伪任务
        ```

        - [ ] 第一项真实任务
          * [x] 第二项带缩进已勾选任务
        - [ ] 第三项真实任务
        """

        let afterToggleZero = MarkdownMediaParser.toggleTaskItem(in: taskDoc, taskIndex: 0)
        XCTAssertTrue(afterToggleZero.contains("- [ ] 代码块内的示例伪任务"), "代码块内的伪列表必须保持原样")
        XCTAssertTrue(afterToggleZero.contains("- [x] 第一项真实任务"))
        XCTAssertTrue(afterToggleZero.contains("  * [x] 第二项带缩进已勾选任务"))

        let afterToggleOne = MarkdownMediaParser.toggleTaskItem(in: afterToggleZero, taskIndex: 1)
        XCTAssertTrue(afterToggleOne.contains("  * [ ] 第二项带缩进已勾选任务"))
        XCTAssertTrue(afterToggleOne.contains("- [ ] 第三项真实任务"))

        // 3. 验证 firstMediaCover 对图片、视频与非法路径的识别
        let imgRecord = SyncDeskRecord(
            id: "cov-img",
            kind: SyncDeskRecord.kindNote,
            title: "含图笔记",
            body: "正文\n\n![设计稿](media/cover_hash_01.png)",
            created: 1,
            updated: 2
        )
        let imgCover = MarkdownMediaParser.firstMediaCover(of: imgRecord)
        XCTAssertEqual(imgCover?.fileName, "cover_hash_01.png")
        XCTAssertEqual(imgCover?.isVideo, false)

        let vidRecord = SyncDeskRecord(
            id: "cov-vid",
            kind: SyncDeskRecord.kindNote,
            title: "含视频笔记",
            body: "录屏记录\n\n![演示](media/demo_hash_02.mp4)",
            created: 1,
            updated: 2
        )
        let vidCover = MarkdownMediaParser.firstMediaCover(of: vidRecord)
        XCTAssertEqual(vidCover?.fileName, "demo_hash_02.mp4")
        XCTAssertEqual(vidCover?.isVideo, true)

        let unsafeRecord = SyncDeskRecord(
            id: "cov-unsafe",
            kind: SyncDeskRecord.kindNote,
            title: "无合法媒体",
            body: "![穿越](media/../../etc/passwd)",
            created: 1,
            updated: 2
        )
        XCTAssertNil(MarkdownMediaParser.firstMediaCover(of: unsafeRecord))
    }

    func testThemeAccentPresetsAndSharedStoragePersistence() {
        // 1. 验证 6 套 PuarThemeAccentPreset 与 PuarAccentRGBPalette 明暗色阶生成
        XCTAssertEqual(PuarThemeAccentPreset.allPresets.count, 6)
        let expectedNames = ["松绿", "海蓝", "靛紫", "玫红", "陶橙", "石墨"]
        XCTAssertEqual(PuarThemeAccentPreset.allPresets.map(\.name), expectedNames)
        XCTAssertEqual(PuarThemeAccentPreset.presetName(for: PuarThemeAccentPreset.oceanBlueRGB), "海蓝")
        XCTAssertEqual(PuarThemeAccentPreset.presetName(for: 0x123456), "自定义")

        for preset in PuarThemeAccentPreset.allPresets {
            let palette = PuarAccentRGBPalette(rgb: preset.rgb)
            XCTAssertEqual(palette.baseRGB, preset.rgb)
            XCTAssertLessThanOrEqual(palette.fill.light, 0xFFFFFF)
            XCTAssertLessThanOrEqual(palette.fill.dark, 0xFFFFFF)
            XCTAssertLessThanOrEqual(palette.soft.light, 0xFFFFFF)
            XCTAssertLessThanOrEqual(palette.soft.dark, 0xFFFFFF)
            XCTAssertNotEqual(palette.fill.light, palette.fill.dark)
            XCTAssertNotEqual(palette.soft.light, palette.soft.dark)
        }

        // 越界色值安全回退至默认松绿
        let fallbackPalette = PuarAccentRGBPalette(rgb: 0x1FF_FFFF)
        XCTAssertEqual(fallbackPalette.baseRGB, PuarThemeAccentPreset.pineGreenRGB)

        // 2. 验证 SharedAppGroupStorage 主题色与快传收发历史增删清持久化
        let suiteName = "com.tiwei.puar.tests.\(UUID().uuidString)"
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("puar_theme_store_\(UUID().uuidString)", isDirectory: true)
        let suiteDefaults = UserDefaults(suiteName: suiteName)!
        defer {
            suiteDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempRoot)
        }

        let store = SharedAppGroupStorage(customRootURL: tempRoot, customDefaults: suiteDefaults)
        XCTAssertEqual(store.accentThemeRGB, PuarThemeAccentPreset.pineGreenRGB)

        store.accentThemeRGB = PuarThemeAccentPreset.terracottaOrangeRGB
        let reloadedStore = SharedAppGroupStorage(customRootURL: tempRoot, customDefaults: suiteDefaults)
        XCTAssertEqual(reloadedStore.accentThemeRGB, PuarThemeAccentPreset.terracottaOrangeRGB)

        reloadedStore.accentThemeRGB = 0x200_0000
        XCTAssertEqual(reloadedStore.accentThemeRGB, PuarThemeAccentPreset.pineGreenRGB)

        let recordA = TransferHistoryRecord(
            id: "hist-a",
            fileName: "设计稿.sketch",
            savedFileName: nil,
            sizeBytes: 2_048,
            direction: .upload,
            peerDeviceName: "Mac Studio",
            completedAtMillis: 1_000
        )
        let recordB = TransferHistoryRecord(
            id: "hist-b",
            fileName: "宣传海报.png",
            savedFileName: "宣传海报.png",
            sizeBytes: 4_096,
            direction: .download,
            peerDeviceName: "Mac Studio",
            completedAtMillis: 2_000
        )
        store.prependTransferHistory(recordA)
        store.prependTransferHistory(recordB)
        XCTAssertEqual(store.loadTransferHistory().map(\.id), ["hist-b", "hist-a"])

        store.deleteTransferHistory(id: "hist-b")
        XCTAssertEqual(store.loadTransferHistory().map(\.id), ["hist-a"])

        store.clearTransferHistory()
        XCTAssertTrue(store.loadTransferHistory().isEmpty)
    }

    func testCompactKeychainSnapshotCompressionAndTrimming() throws {
        // 构造含大量 Base64 缩略图与常用片段的剪贴板快照，验证 zlib 压缩与超限瘦身还原
        let largeThumb = String(repeating: "AbCdEf0123456789", count: 900)
        var macEntries: [SyncClipEntry] = []
        for idx in 0..<25 {
            let isImg = (idx % 3 == 0)
            let kind = isImg ? SyncClipEntry.kindImage : SyncClipEntry.kindText
            let text: String? = isImg ? nil : "跨端文本记录 #\(idx)"
            let mediaId: String? = isImg ? "img_\(idx).png" : nil
            let thumb: String? = isImg ? largeThumb : nil
            macEntries.append(
                SyncClipEntry(
                    id: "clip-\(idx)",
                    origin: SyncClipEntry.originMac,
                    deviceName: "ctop MacBook Pro",
                    kind: kind,
                    text: text,
                    mediaId: mediaId,
                    thumbnailBase64: thumb,
                    createdAt: Int64(10_000 - idx)
                )
            )
        }
        let snippets = [
            SyncSnippet(id: "s1", groupId: "g1", groupName: "常用回复", name: "收货地址", text: "上海市浦东新区张江路 88 号")
        ]
        let snapshot = SharedClipboardSnapshot(
            config: ClipboardSyncConfig(enabled: true, maxHistoryCount: 50, syncText: true, syncImage: true, syncVideo: false, syncSnippets: true),
            macItems: macEntries,
            phoneItems: [],
            snippetGroups: [SyncSnippetGroup(id: "g1", name: "常用回复", position: 0)],
            snippets: snippets,
            updatedAtMillis: 1_735_444_000_000
        )

        let encoded = try XCTUnwrap(PuarKeychainStore.encodeCompactSnapshot(snapshot, maxBytes: 4_096))
        XCTAssertLessThanOrEqual(encoded.count, 4_096)

        let decoded = try XCTUnwrap(PuarKeychainStore.decodeCompactSnapshot(encoded))
        XCTAssertEqual(decoded.updatedAtMillis, snapshot.updatedAtMillis)
        XCTAssertEqual(decoded.macItems.count, 25)
        XCTAssertEqual(decoded.snippets.count, 1)
        XCTAssertEqual(decoded.snippets.first?.text, "上海市浦东新区张江路 88 号")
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

/// 线程安全的测试虚拟时钟容器。
private final class UnsafeSendableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var currentMillis: Int64

    init(initial: Int64) {
        self.currentMillis = initial
    }

    func now() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return currentMillis
    }

    func advance(_ delta: Int64) {
        lock.lock()
        currentMillis += delta
        lock.unlock()
    }
}
