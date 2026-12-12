import AppKit
import Darwin
import Foundation
import XCTest
@testable import Shoubian

final class TransferTests: XCTestCase {
    func testFilenameSanitizationAndUniqueResolution() throws {
        XCTAssertEqual(TransferFilenameResolver.sanitize("../../secret/demo.mp4"), "demo.mp4")
        XCTAssertEqual(TransferFilenameResolver.sanitize("%E5%BD%95%E5%B1%8F%202026.mp4"), "录屏 2026.mp4")
        XCTAssertEqual(TransferFilenameResolver.sanitize("...hidden.png"), "hidden.png")
        XCTAssertFalse(TransferFilenameResolver.sanitize("   ").isEmpty)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("puar-transfer-name-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = TransferFilenameResolver.uniqueURL(in: dir, rawFileName: "screen.mp4")
        XCTAssertEqual(first.lastPathComponent, "screen.mp4")
        try Data("a".utf8).write(to: first)

        let second = TransferFilenameResolver.uniqueURL(in: dir, rawFileName: "screen.mp4")
        XCTAssertEqual(second.lastPathComponent, "screen (1).mp4")
        try Data("b".utf8).write(to: second)

        let third = TransferFilenameResolver.uniqueURL(in: dir, rawFileName: "screen.mp4")
        XCTAssertEqual(third.lastPathComponent, "screen (2).mp4")
    }

    func testQRPayloadAndImageGeneration() throws {
        let uri = TransferQRCode.pairingURI(
            deviceId: "dev-123",
            deviceName: "公司 Mac",
            hosts: ["192.168.1.20", "10.0.0.5"],
            port: 52310,
            qrPairCode: "abcdef012345"
        )
        let components = try XCTUnwrap(URLComponents(string: uri))
        XCTAssertEqual(components.scheme, "puardrop")
        XCTAssertEqual(components.host, "pair")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["id"], "dev-123")
        XCTAssertEqual(items["name"], "公司 Mac")
        XCTAssertEqual(items["hosts"], "192.168.1.20,10.0.0.5")
        XCTAssertEqual(items["port"], "52310")
        XCTAssertEqual(items["code"], "abcdef012345")

        let image = TransferQRCode.makeImage(from: uri, size: 200)
        XCTAssertNotNil(image)
        XCTAssertGreaterThan(image?.size.width ?? 0, 100)
    }

    @MainActor
    func testEndToEndPairingAuthenticationAndStreamingUpload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("puar-transfer-e2e-\(UUID().uuidString)", isDirectory: true)
        let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = TransferStore(fileURL: root.appendingPathComponent("transfer.json"))
        let controller = TransferController(store: store, loopbackOnly: true)
        controller.saveDirectoryPath = downloads.path
        controller.updateDeviceName("测试电脑")
        controller.updatePasscode("884422")
        controller.updateRequirePasscode(true)

        // 使用随机空闲端口避免与本机已运行服务冲突。
        var initialConfig = store.load()
        initialConfig.preferredPort = 0
        initialConfig.saveDirectoryPath = downloads.path
        store.save(initialConfig)

        let serverController = TransferController(store: store, loopbackOnly: true)
        defer { serverController.shutdown() }
        serverController.start()

        for _ in 0..<50 where !serverController.running {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertTrue(serverController.running, "快传 HTTP 服务应成功启动")
        let port = serverController.actualPort
        XCTAssertGreaterThan(port, 0)

        let baseURL = URL(string: "http://127.0.0.1:\(port)")!
        let session = URLSession(configuration: .ephemeral)

        // 1. 查询设备公开信息。
        let (infoData, infoResp) = try await session.data(from: baseURL.appendingPathComponent("api/info"))
        XCTAssertEqual((infoResp as? HTTPURLResponse)?.statusCode, 200)
        let infoJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: infoData) as? [String: Any])
        XCTAssertEqual(infoJSON["deviceName"] as? String, "测试电脑")
        XCTAssertEqual(infoJSON["requiresPasscode"] as? Bool, true)

        // 2. 错误密码应返回 401。
        var badPairReq = URLRequest(url: baseURL.appendingPathComponent("api/pair"))
        badPairReq.httpMethod = "POST"
        badPairReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "mode": "passcode",
            "passcode": "000000",
            "clientId": "phone-1",
            "clientName": "Pixel 9"
        ])
        let (_, badPairResp) = try await session.data(for: badPairReq)
        XCTAssertEqual((badPairResp as? HTTPURLResponse)?.statusCode, 401)

        // 3. 正确密码配对成功并签发持久 Token。
        var passPairReq = URLRequest(url: baseURL.appendingPathComponent("api/pair"))
        passPairReq.httpMethod = "POST"
        passPairReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "mode": "passcode",
            "passcode": "884422",
            "clientId": "phone-1",
            "clientName": "Pixel 9"
        ])
        let (passData, passResp) = try await session.data(for: passPairReq)
        XCTAssertEqual((passResp as? HTTPURLResponse)?.statusCode, 200)
        let passJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: passData) as? [String: Any])
        let token = try XCTUnwrap(passJSON["token"] as? String)
        XCTAssertFalse(token.isEmpty)

        // 4. 二维码模式配对成功。
        var qrPairReq = URLRequest(url: baseURL.appendingPathComponent("api/pair"))
        qrPairReq.httpMethod = "POST"
        qrPairReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "mode": "qr",
            "qrCode": serverController.qrPairCode,
            "clientId": "phone-2",
            "clientName": "测试安卓机"
        ])
        let (qrData, qrResp) = try await session.data(for: qrPairReq)
        XCTAssertEqual((qrResp as? HTTPURLResponse)?.statusCode, 200)
        let qrJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: qrData) as? [String: Any])
        let qrToken = try XCTUnwrap(qrJSON["token"] as? String)
        XCTAssertNotEqual(token, qrToken)

        // 5. 校验 Token Ping 接口。
        var pingReq = URLRequest(url: baseURL.appendingPathComponent("api/ping"))
        pingReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, pingResp) = try await session.data(for: pingReq)
        XCTAssertEqual((pingResp as? HTTPURLResponse)?.statusCode, 200)

        // 6. 流式上传 1.5MB 模拟录屏文件（中文文件名），验证完整落盘且无临时残留。
        var payload = Data(count: 1_536_000)
        payload.withUnsafeMutableBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<1_536_000 { ptr[i] = UInt8(truncatingIfNeeded: i * 31 + 7) }
        }
        let rawName = "调试录屏_01.mp4".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        var uploadReq = URLRequest(url: baseURL.appendingPathComponent("api/upload"))
        uploadReq.httpMethod = "POST"
        uploadReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        uploadReq.setValue(rawName, forHTTPHeaderField: "X-File-Name")
        uploadReq.setValue("Pixel 9".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), forHTTPHeaderField: "X-Device-Name")
        uploadReq.httpBody = payload

        let (uploadData, uploadResp) = try await session.data(for: uploadReq)
        XCTAssertEqual((uploadResp as? HTTPURLResponse)?.statusCode, 200)
        let uploadJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: uploadData) as? [String: Any])
        XCTAssertEqual(uploadJSON["savedName"] as? String, "调试录屏_01.mp4")
        XCTAssertEqual(uploadJSON["bytes"] as? Int, payload.count)

        let savedFile = downloads.appendingPathComponent("调试录屏_01.mp4")
        let savedData = try Data(contentsOf: savedFile)
        XCTAssertEqual(savedData, payload)

        // 同名文件二次上传应自动重命名，不覆盖原文件。
        let (uploadData2, uploadResp2) = try await session.data(for: uploadReq)
        XCTAssertEqual((uploadResp2 as? HTTPURLResponse)?.statusCode, 200)
        let uploadJSON2 = try XCTUnwrap(JSONSerialization.jsonObject(with: uploadData2) as? [String: Any])
        XCTAssertEqual(uploadJSON2["savedName"] as? String, "调试录屏_01 (1).mp4")

        // 验证无 .part 残留且历史记录同步刷新。
        let contents = try FileManager.default.contentsOfDirectory(atPath: downloads.path)
        XCTAssertFalse(contents.contains(where: { $0.hasSuffix(".part") }))
        for _ in 0..<30 where serverController.records.count < 2 {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertEqual(serverController.records.count, 2)

        // 7. 移除信任设备后原 Token 立即失效。
        let firstDevice = try XCTUnwrap(serverController.trustedDevices.first(where: { $0.clientId == "phone-1" }))
        serverController.removeTrustedDevice(firstDevice)
        let (_, revokedResp) = try await session.data(for: pingReq)
        XCTAssertEqual((revokedResp as? HTTPURLResponse)?.statusCode, 401)
    }

    @MainActor
    func testComputerToPhoneOutboxDownloadAndAck() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("puar-transfer-outbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let sampleFile = root.appendingPathComponent("测试发给手机.bin")
        var sampleBytes = Data(count: 1_048_576)
        sampleBytes.withUnsafeMutableBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<1_048_576 { ptr[i] = UInt8(truncatingIfNeeded: i * 13 + 5) }
        }
        try sampleBytes.write(to: sampleFile)

        let store = TransferStore(fileURL: root.appendingPathComponent("transfer.json"))
        var cfg = store.load()
        cfg.preferredPort = 0
        cfg.passcode = "112233"
        cfg.requirePasscode = true
        store.save(cfg)

        let controller = TransferController(store: store, loopbackOnly: true)
        defer { controller.shutdown() }
        controller.start()
        for _ in 0..<50 where !controller.running {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertTrue(controller.running)
        let baseURL = URL(string: "http://127.0.0.1:\(controller.actualPort)")!
        let session = URLSession(configuration: .ephemeral)

        // 先配对获取 Token。
        var pairReq = URLRequest(url: baseURL.appendingPathComponent("api/pair"))
        pairReq.httpMethod = "POST"
        pairReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "mode": "passcode",
            "passcode": "112233",
            "clientId": "phone-outbox",
            "clientName": "我的安卓手机"
        ])
        let (pairData, pairResp) = try await session.data(for: pairReq)
        XCTAssertEqual((pairResp as? HTTPURLResponse)?.statusCode, 200)
        let pairJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: pairData) as? [String: Any])
        let token = try XCTUnwrap(pairJSON["token"] as? String)

        // 电脑右键把文件放入发往手机队列。
        XCTAssertEqual(controller.enqueueOutgoingFiles([sampleFile]), 1)

        // 手机轮询 /api/outbox。
        var outboxReq = URLRequest(url: baseURL.appendingPathComponent("api/outbox"))
        outboxReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (outboxData, outboxResp) = try await session.data(for: outboxReq)
        XCTAssertEqual((outboxResp as? HTTPURLResponse)?.statusCode, 200)
        let outboxJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: outboxData) as? [String: Any])
        let items = try XCTUnwrap(outboxJSON["items"] as? [[String: Any]])
        XCTAssertEqual(items.count, 1)
        let itemID = try XCTUnwrap(items.first?["id"] as? String)
        XCTAssertEqual(items.first?["fileName"] as? String, "测试发给手机.bin")

        // 轮询后电脑端应感知手机当前在线。
        for _ in 0..<20 where !controller.hasActiveConnectedPhone {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertTrue(controller.hasActiveConnectedPhone)
        XCTAssertEqual(controller.activePhoneName, "我的安卓手机")

        // 手机流式下载该文件并逐字节校验完整性。
        var downloadReq = URLRequest(url: URL(string: "http://127.0.0.1:\(controller.actualPort)/api/outbox/download?id=\(itemID)")!)
        downloadReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (downloadedData, downloadResp) = try await session.data(for: downloadReq)
        XCTAssertEqual((downloadResp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(downloadedData, sampleBytes)

        // 手机发送签收确认，队列清空且电脑端标记为已送达。
        var ackReq = URLRequest(url: baseURL.appendingPathComponent("api/outbox/ack"))
        ackReq.httpMethod = "POST"
        ackReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        ackReq.httpBody = try JSONSerialization.data(withJSONObject: ["id": itemID])
        let (_, ackResp) = try await session.data(for: ackReq)
        XCTAssertEqual((ackResp as? HTTPURLResponse)?.statusCode, 200)

        for _ in 0..<20 where controller.outgoingTransfers.first?.status != .delivered {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertEqual(controller.outgoingTransfers.first?.status, .delivered)

        let (outboxAfterData, _) = try await session.data(for: outboxReq)
        let outboxAfterJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: outboxAfterData) as? [String: Any])
        let remaining = try XCTUnwrap(outboxAfterJSON["items"] as? [[String: Any]])
        XCTAssertTrue(remaining.isEmpty)
    }

    func testUDPDiscoveryRespondsToProbe() throws {
        let testPort = UInt16.random(in: 54000...59000)
        let service = TransferDiscoveryService(udpPort: testPort, loopbackOnly: true)
        let announce = TransferAnnouncePayload(
            type: TransferProtocol.announceType,
            v: TransferProtocol.version,
            deviceId: "mac-udp-test",
            deviceName: "家里 Mac",
            host: "127.0.0.1",
            hosts: ["127.0.0.1"],
            port: 52310,
            requiresPasscode: true
        )
        service.start(payload: announce, broadcastAddresses: ["127.0.0.1"])
        defer { service.stop() }

        // 等待异步队列完成套接字绑定。
        Thread.sleep(forTimeInterval: 0.15)

        let clientFD = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        XCTAssertGreaterThanOrEqual(clientFD, 0)
        defer { Darwin.close(clientFD) }

        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = testPort.bigEndian
        _ = inet_pton(AF_INET, "127.0.0.1", &dest.sin_addr)

        let probe = Data("{\"type\":\"puar_drop_probe\",\"v\":1}".utf8)
        let sent = probe.withUnsafeBytes { raw in
            withUnsafePointer(to: &dest) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.sendto(clientFD, raw.baseAddress!, probe.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        XCTAssertEqual(sent, probe.count)

        var buffer = [UInt8](repeating: 0, count: 2048)
        let received = Darwin.recvfrom(clientFD, &buffer, buffer.count, 0, nil, nil)
        guard received > 0 else {
            XCTFail("应当收到电脑端单播回复的发现数据包")
            return
        }

        let replyData = Data(buffer[0..<received])
        let decoded = try JSONDecoder().decode(TransferAnnouncePayload.self, from: replyData)
        XCTAssertEqual(decoded.type, TransferProtocol.announceType)
        XCTAssertEqual(decoded.deviceId, "mac-udp-test")
        XCTAssertEqual(decoded.deviceName, "家里 Mac")
        XCTAssertEqual(decoded.port, 52310)
    }

    @MainActor
    func testEmbeddedWebH5PageTextShareAndQueryTokenDownload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("puar-transfer-web-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let webURL = TransferQRCode.webPairingURL(
            deviceId: "dev-web",
            deviceName: "测试 Mac",
            hosts: ["192.168.1.9"],
            port: 52310,
            qrPairCode: "code999"
        )
        let components = try XCTUnwrap(URLComponents(string: webURL))
        XCTAssertEqual(components.scheme, "http")
        XCTAssertEqual(components.host, "192.168.1.9")
        XCTAssertEqual(components.port, 52310)

        let store = TransferStore(fileURL: root.appendingPathComponent("transfer.json"))
        var cfg = store.load()
        cfg.preferredPort = 0
        cfg.passcode = "246810"
        cfg.requirePasscode = true
        store.save(cfg)

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let controller = TransferController(store: store, loopbackOnly: true, pasteboard: pasteboard)
        defer { controller.shutdown() }
        controller.start()
        for _ in 0..<50 where !controller.running {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertTrue(controller.running)

        let baseURL = URL(string: "http://127.0.0.1:\(controller.actualPort)")!
        let session = URLSession(configuration: .ephemeral)

        // 验证内嵌 H5 页面与品牌图标正常输出。
        let (htmlData, htmlResp) = try await session.data(from: baseURL)
        XCTAssertEqual((htmlResp as? HTTPURLResponse)?.statusCode, 200)
        let html = String(decoding: htmlData, as: UTF8.self)
        XCTAssertTrue(html.contains("Puar 快传"))
        XCTAssertTrue(html.contains("/api/upload"))

        let (svgData, svgResp) = try await session.data(from: baseURL.appendingPathComponent("favicon.svg"))
        XCTAssertEqual((svgResp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(String(decoding: svgData, as: UTF8.self).contains("<svg"))

        // 配对并测试浏览器查询参数下载与快捷文本发送。
        var pairReq = URLRequest(url: baseURL.appendingPathComponent("api/pair"))
        pairReq.httpMethod = "POST"
        pairReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "mode": "passcode",
            "passcode": "246810",
            "clientId": "web-safari",
            "clientName": "iPhone 网页版"
        ])
        let (pairData, _) = try await session.data(for: pairReq)
        let pairJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: pairData) as? [String: Any])
        let token = try XCTUnwrap(pairJSON["token"] as? String)

        let sample = root.appendingPathComponent("网页下载测试.txt")
        try Data("hello puar web".utf8).write(to: sample)
        XCTAssertEqual(controller.enqueueOutgoingFiles([sample]), 1)
        let itemId = try XCTUnwrap(controller.outgoingTransfers.first?.id.uuidString.lowercased())

        let dlURL = URL(string: "http://127.0.0.1:\(controller.actualPort)/api/outbox/download?id=\(itemId)&token=\(token)")!
        let (dlData, dlResp) = try await session.data(from: dlURL)
        let httpResp = try XCTUnwrap(dlResp as? HTTPURLResponse)
        XCTAssertEqual(httpResp.statusCode, 200)
        XCTAssertEqual(String(decoding: dlData, as: UTF8.self), "hello puar web")
        XCTAssertTrue((httpResp.value(forHTTPHeaderField: "Content-Disposition") ?? "").contains("attachment"))

        var textReq = URLRequest(url: baseURL.appendingPathComponent("api/text"))
        textReq.httpMethod = "POST"
        textReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        textReq.httpBody = try JSONSerialization.data(withJSONObject: ["text": "来自 iPhone 的测试文字"])
        let (_, textResp) = try await session.data(for: textReq)
        XCTAssertEqual((textResp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(pasteboard.string(forType: .string), "来自 iPhone 的测试文字")
        XCTAssertFalse(controller.statusMessage.contains("来自 iPhone 的测试文字"))
        textReq.httpBody = try JSONSerialization.data(withJSONObject: ["text": "   "])
        let (_, emptyResp) = try await session.data(for: textReq)
        XCTAssertEqual((emptyResp as? HTTPURLResponse)?.statusCode, 400)
        XCTAssertEqual(pasteboard.string(forType: .string), "来自 iPhone 的测试文字")
    }

    func testSemanticVersionAndReleaseSelection() throws {
        XCTAssertTrue(AppUpdater.isVersionNewer("1.8.0", than: "1.7.0"))
        XCTAssertTrue(AppUpdater.isVersionNewer("1.8.0", than: "1.8.0-beta.1"))
        XCTAssertTrue(AppUpdater.isVersionNewer("1.8.0-beta.2", than: "1.8.0-beta.1"))
        XCTAssertFalse(AppUpdater.isVersionNewer("1.8.0-beta.1", than: "1.8.0"))
        XCTAssertFalse(AppUpdater.isVersionNewer("1.7.0", than: "1.7.0"))

        let json = """
        [
          {
            "tag_name": "v1.8.0-beta.1",
            "name": "Puar v1.8.0-beta.1",
            "body": "新增移动 H5 网页快传",
            "html_url": "https://github.com/ctop007/Puar/releases/tag/v1.8.0-beta.1",
            "published_at": "2026-12-08T00:00:00Z",
            "draft": false,
            "prerelease": true,
            "assets": [
              {"name": "Puar-macOS-v1.8.0-beta.1.zip", "browser_download_url": "https://github.com/ctop007/Puar/releases/download/v1.8.0-beta.1/Puar-macOS-v1.8.0-beta.1.zip", "size": 123456}
            ]
          },
          {
            "tag_name": "v1.7.0",
            "name": "Puar v1.7.0",
            "body": "正式版",
            "html_url": "https://github.com/ctop007/Puar/releases/tag/v1.7.0",
            "published_at": "2026-12-01T00:00:00Z",
            "draft": false,
            "prerelease": false,
            "assets": []
          }
        ]
        """
        let withPre = try XCTUnwrap(AppUpdater.selectLatestRelease(from: Data(json.utf8), includePrerelease: true))
        XCTAssertEqual(withPre.tagName, "v1.8.0-beta.1")
        XCTAssertEqual(withPre.assetName, "Puar-macOS-v1.8.0-beta.1.zip")

        let stableOnly = try XCTUnwrap(AppUpdater.selectLatestRelease(from: Data(json.utf8), includePrerelease: false))
        XCTAssertEqual(stableOnly.tagName, "v1.7.0")
    }
}
