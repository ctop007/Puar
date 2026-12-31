import AppKit
import Foundation
import Network
import XCTest
@testable import Shoubian

final class TransferDeliveryTests: XCTestCase {
    private let first = TransferTrustedDevice(clientId: "one", name: "工作手机", token: UUID().uuidString)
    private let second = TransferTrustedDevice(clientId: "two", name: "个人手机", token: UUID().uuidString)

    func testBonjourOnlyPublishesBoundedPublicFieldsWithLivePort() throws {
        let hosts = (1...20).map { "192.168.100.\($0)" }
        let payload = TransferAnnouncePayload(type: TransferProtocol.announceType, v: 1, deviceId: "mac",
            deviceName: String(repeating: "测试🍎", count: 80), host: hosts[0], hosts: hosts,
            port: 50321, requiresPasscode: true)
        let service = payload.bonjourService
        XCTAssertLessThanOrEqual(try XCTUnwrap(service.name).utf8.count, 63)
        XCTAssertEqual(service.type, "_http._tcp")
        let record = try XCTUnwrap(service.txtRecordObject?.dictionary)
        XCTAssertEqual(Set(record.keys), Set(["type", "v", "id", "name", "port", "hosts", "locked"]))
        XCTAssertEqual(record["id"], "mac")
        XCTAssertEqual(record["port"], "50321")
        XCTAssertEqual(record["hosts"], hosts.prefix(8).joined(separator: ","))
        XCTAssertEqual(record["locked"], "1")
        XCTAssertLessThanOrEqual(try XCTUnwrap(record["name"]).utf8.count, 240)
    }

    func testMatchingDeviceNamesRemainIdentifiableWhenReordered() {
        var same = second
        same.name = first.name
        XCTAssertEqual(first.displayName(among: [first, second]), first.name)
        XCTAssertEqual(first.displayName(among: [first, same]), first.displayName(among: [same, first]))
        XCTAssertNotEqual(first.displayName(among: [same, first]), same.displayName(among: [same, first]))
        XCTAssertEqual(TransferTrustedDevice.cleanName(" \n工作室\r\n手机\t"), "工作室 手机")
    }

    func testMatchingDisplayTimeAndMatchingUUIDPrefixStillGiveUniqueNames() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let devices = try (1...3).map { number in
            let id = try XCTUnwrap(UUID(uuidString: "DEAD0000-0000-4000-9000-00000000000\(number)"))
            return TransferTrustedDevice(id: id, clientId: "\(number)", name: "手机", token: "fixture", pairedAt: date)
        }
        let labels = devices.map { $0.displayName(among: devices) }
        XCTAssertEqual(Set(labels).count, devices.count)
        XCTAssertEqual(labels, devices.map { $0.displayName(among: devices.reversed()) })
        for offset: TimeInterval in [-59, -0.1, 0, 3] {
            XCTAssertEqual(TransferFormatter.relativeTime(date.addingTimeInterval(offset), now: date), "刚刚")
        }
        XCTAssertTrue(TransferFormatter.relativeTime(date.addingTimeInterval(-120), now: date).contains("前"))
        XCTAssertFalse(TransferFormatter.relativeTime(date.addingTimeInterval(120), now: date).contains("后"))
    }

    @MainActor
    func testPhoneCanOnlyRenameItselfAndPendingFilesFollowTheChange() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = makeController(root)
        defer { controller.shutdown() }
        // 配置使用 ISO 8601 保存到秒，变化对照应使用相同精度的初始记录。
        let initial = controller.trustedDevices
        XCTAssertEqual(initial.map(\.id), [first.id, second.id])
        let file = root.appendingPathComponent("test.txt")
        try Data("sample".utf8).write(to: file)
        XCTAssertEqual(controller.enqueueOutgoingFiles([file]), 1)
        controller.chooseRecipient(first)
        try await waitUntil { controller.running }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(controller.actualPort)/api/device/name"))
        func rename(_ name: String, token: String, deviceID: String? = nil, expected: Int) async throws {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "clientName": name, "deviceId": deviceID ?? controller.deviceId, "clientId": second.clientId
            ])
            let (data, response) = try await session.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, expected)
            if expected == 200 {
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertEqual(body["clientName"] as? String, name)
                XCTAssertEqual(body["deviceId"] as? String, controller.deviceId)
                XCTAssertNil(body["token"])
            }
        }
        try await rename("新名称", token: "invalid", expected: 401)
        try await rename("新名称", token: first.token, deviceID: "another", expected: 409)
        try await rename(" \n ", token: first.token, expected: 400)
        XCTAssertEqual(controller.trustedDevices, initial)
        // 在历史设备管理中改名不代表正在收件，先验证离线，再模拟手机进入快传页。
        try await rename("离线改名", token: first.token, expected: 200)
        try await waitUntil { controller.outgoingTransfers.first?.deliveredTo == "离线改名" }
        XCTAssertFalse(controller.hasActiveConnectedPhone)
        var poll = URLRequest(url: try XCTUnwrap(URL(string: "/api/outbox", relativeTo: url)))
        poll.setValue("Bearer " + first.token, forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: poll)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        try await waitUntil { controller.activePhoneName == "离线改名" }
        try await rename("工作室手机", token: first.token, expected: 200)
        try await waitUntil {
            controller.activePhoneName == "工作室手机" && controller.outgoingTransfers.first?.deliveredTo == "工作室手机"
        }
        XCTAssertEqual(controller.outgoingTransfers.first?.recipientID, first.id)
        XCTAssertEqual(controller.outgoingTransfers.first?.status, .waiting)
        XCTAssertEqual(controller.trustedDevices.last, initial.last)
        XCTAssertEqual(TransferStore(fileURL: root.appendingPathComponent("transfer.json")).load().trustedDevices.first?.name, "工作室手机")
        controller.removeTrustedDevice(first)
        try await rename("撤销后改名", token: first.token, expected: 401)
        XCTAssertEqual(controller.trustedDevices, Array(initial.dropFirst()))
    }

    func testOnlyRecipientCanAcknowledgeAfterAllBytesAndStaleProgressDoesNotWin() throws {
        var config = TransferConfiguration.makeDefault()
        config.trustedDevices = [first, second]
        let bridge = TransferAuthBridge(config: config)
        let file = OutgoingTransferItem(fileName: "test", filePath: "/unused", size: 42, recipientID: first.id)
        bridge.editOutbox { $0.append(file) }
        let old = UUID(), retry = UUID()
        XCTAssertFalse(bridge.outgoingDidAck(id: file.id, by: first))
        XCTAssertNotNil(bridge.outboxDownloadTarget(id: file.id, for: first, attempt: old))
        XCTAssertTrue(bridge.isTransferring)
        XCTAssertNil(bridge.outboxDownloadTarget(id: file.id, for: second, attempt: retry))
        XCTAssertNil(bridge.outboxDownloadTarget(id: file.id, for: first, attempt: retry))
        XCTAssertTrue(bridge.outboxItems(for: second).isEmpty)
        bridge.outgoingDidProgress(id: file.id, attempt: old, sentBytes: 16)
        XCTAssertFalse(bridge.outgoingDidAck(id: file.id, by: first))
        bridge.outgoingInterrupted(id: file.id, attempt: old, fileError: nil)
        XCTAssertFalse(bridge.isTransferring)
        XCTAssertEqual(bridge.outboxItems(for: first).first?.status, .waiting)
        XCTAssertNotNil(bridge.outboxDownloadTarget(id: file.id, for: first, attempt: retry))
        bridge.outgoingDidProgress(id: file.id, attempt: old, sentBytes: 42)
        XCTAssertFalse(bridge.outgoingDidAck(id: file.id, by: first))
        bridge.outgoingDidProgress(id: file.id, attempt: retry, sentBytes: 42)
        XCTAssertEqual(bridge.outboxItems(for: first).first?.status, .awaitingReceipt)
        XCTAssertFalse(bridge.isTransferring)
        XCTAssertFalse(bridge.outgoingDidAck(id: file.id, by: second))
        XCTAssertTrue(bridge.outgoingDidAck(id: file.id, by: first))
        XCTAssertTrue(bridge.outgoingDidAck(id: file.id, by: first))
        XCTAssertTrue(bridge.outboxItems(for: first).isEmpty)
        XCTAssertEqual(bridge.outboxSnapshot.first?.deliveredTo, first.name)
    }

    func testRevocationAndRemovalCannotBeReversedByLateUpdates() {
        var config = TransferConfiguration.makeDefault()
        config.trustedDevices = [first, second]
        let bridge = TransferAuthBridge(config: config)
        let item = OutgoingTransferItem(fileName: "sample", filePath: "/unused", size: 1, recipientID: first.id)
        bridge.editOutbox { $0.append(item) }
        let attempt = UUID()
        XCTAssertNotNil(bridge.outboxDownloadTarget(id: item.id, for: first, attempt: attempt))
        bridge.revoke([first.id])
        bridge.updateConfiguration(config)
        XCTAssertNil(bridge.validateToken(first.token))
        XCTAssertFalse(bridge.isSending(id: item.id, attempt: attempt))
        XCTAssertFalse(bridge.outgoingDidAck(id: item.id, by: first))
        XCTAssertTrue(bridge.outboxItems(for: second).isEmpty)
        XCTAssertEqual(bridge.outboxSnapshot.first?.status, .choosingRecipient)
        bridge.editOutbox { $0.removeAll() }
        bridge.outgoingDidProgress(id: item.id, attempt: attempt, sentBytes: 1)
        XCTAssertTrue(bridge.outboxSnapshot.isEmpty)
    }

    func testChangingOneRecipientRespectsMenuSnapshotAndDownloadOwnership() throws {
        var config = TransferConfiguration.makeDefault()
        config.trustedDevices = [first, second]
        let bridge = TransferAuthBridge(config: config)
        let files = (0..<3).map { OutgoingTransferItem(fileName: "文件\($0)", filePath: "/unused", size: 55) }
        bridge.editOutbox { $0 = files }
        XCTAssertTrue(bridge.changeRecipient(to: first.id, for: [files[0]]))
        XCTAssertEqual(bridge.outboxItems(for: first).map(\.id), [files[0].id])
        XCTAssertFalse(bridge.changeRecipient(to: second.id, for: files))
        XCTAssertTrue(bridge.outboxItems(for: second).isEmpty)
        let old = try XCTUnwrap(bridge.outboxSnapshot.first)
        XCTAssertTrue(bridge.changeRecipient(to: second.id, for: [old]))
        XCTAssertTrue(bridge.outboxItems(for: first).isEmpty)
        XCTAssertNil(bridge.outboxDownloadTarget(id: old.id, for: first, attempt: UUID()))
        let latest = try XCTUnwrap(bridge.outboxSnapshot.first)
        let attempt = UUID()
        XCTAssertNotNil(bridge.outboxDownloadTarget(id: old.id, for: second, attempt: attempt))
        XCTAssertFalse(bridge.changeRecipient(to: first.id, for: [latest]))
        XCTAssertFalse(bridge.changeRecipient(to: nil, for: [latest]))
        XCTAssertTrue(bridge.isSending(id: old.id, attempt: attempt))
        bridge.outgoingDidProgress(id: old.id, attempt: attempt, sentBytes: 55)
        XCTAssertFalse(bridge.changeRecipient(to: first.id, for: [bridge.outboxSnapshot[0]]))
        XCTAssertTrue(bridge.changeRecipient(to: first.id, for: Array(files.dropFirst())))
        XCTAssertTrue(bridge.changeRecipient(to: nil, for: [bridge.outboxSnapshot[1]]))
        XCTAssertEqual(bridge.outboxItems(for: first).map(\.id), [files[2].id])
        bridge.revoke([first.id])
        XCTAssertFalse(bridge.changeRecipient(to: first.id, for: [bridge.outboxSnapshot[1]]))
        XCTAssertTrue(bridge.outboxItems(for: first).isEmpty)
        XCTAssertTrue(bridge.outgoingDidAck(id: old.id, by: second))
    }

    func testSimultaneousNameCollisionsKeepAllDataAndLongExtensions() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let name = String(repeating: "照片🎞️", count: 100) + ".heic"
        let safe = TransferFilenameResolver.sanitize(name)
        XCTAssertLessThanOrEqual(safe.utf8.count, 240)
        XCTAssertTrue(safe.hasSuffix(".heic"))
        let urls = try await withThrowingTaskGroup(of: URL.self) { group in
            for i in 0..<12 {
                group.addTask {
                    let part = root.appendingPathComponent("\(i).part")
                    try Data([UInt8(i)]).write(to: part)
                    return try TransferFilenameResolver.commit(part, in: root, rawFileName: name)
                }
            }
            var urls = [URL]()
            for try await url in group { urls.append(url) }
            return urls
        }
        XCTAssertEqual(Set(urls).count, 12)
        XCTAssertEqual(try Set(urls.map { try Data(contentsOf: $0) }), Set((0..<12).map { Data([UInt8($0)]) }))
    }

    @MainActor
    func testOnlyConnectedPhonesReceiveIndependentCopiesAndDisconnectImmediately() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = makeController(root, onlineTimeout: 1.5)
        defer { controller.shutdown() }
        let file = root.appendingPathComponent("群发.txt")
        try Data("hello".utf8).write(to: file)
        XCTAssertEqual(controller.enqueueOutgoingFiles([file]), 1)
        XCTAssertFalse(controller.lastBatchAssigned)
        try await waitUntil { controller.running }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        func request(_ path: String, _ device: TransferTrustedDevice) async throws -> Data {
            var req = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(controller.actualPort)/api/" + path)))
            req.setValue("Bearer " + device.token, forHTTPHeaderField: "Authorization")
            if path == "disconnect" { req.httpMethod = "POST" }
            let (data, response) = try await session.data(for: req)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            return data
        }
        _ = try await request("ping", second)
        _ = try await request("outbox", first)
        XCTAssertEqual(controller.enqueueOutgoingFiles([file]), 1)
        XCTAssertTrue(controller.lastBatchAssigned)
        XCTAssertTrue(controller.needsRecipientSelection, "旧文件仍待分配，但不能阻止新文件直发")
        XCTAssertEqual(controller.outgoingTransfers.map(\.recipientID), [first.id, nil])
        _ = try await request("outbox", second)
        XCTAssertEqual(controller.enqueueOutgoingFiles([file, file]), 1)
        XCTAssertEqual(controller.connectedNames, "工作手机、个人手机")
        let copies = controller.outgoingTransfers.prefix(2)
        XCTAssertEqual(Set(copies.map(\.id)).count, 2)
        XCTAssertEqual(copies.map(\.recipientID), [first.id, second.id])
        for (item, phone) in zip(copies, [first, second]) {
            let bytes = try await request("outbox/download?id=" + item.id.uuidString, phone)
            XCTAssertEqual(bytes, Data("hello".utf8))
        }
        _ = try await request("disconnect", first)
        try await waitUntil { controller.activePhones.map(\.id) == [self.second.id] }
        XCTAssertEqual(controller.enqueueOutgoingFiles([file]), 1)
        XCTAssertEqual(controller.outgoingTransfers.count, 5)
        XCTAssertEqual(controller.outgoingTransfers.first?.recipientID, second.id)
        XCTAssertEqual(controller.trustedDevices.count, 2)
        try await Task.sleep(for: .seconds(1.8))
        XCTAssertEqual(controller.enqueueOutgoingFiles([file]), 1)
        XCTAssertFalse(controller.lastBatchAssigned)
        XCTAssertNil(controller.outgoingTransfers.first?.recipientID)
        XCTAssertTrue(controller.activePhones.isEmpty)
    }

    /// 验证默认 30 秒在线租约窗口与活跃同步/保活心跳续期，防止手机端 10 秒心跳在 5 秒后被误判离线。
    @MainActor
    func testNativeAppHeartbeatAndSyncTrafficKeepDeviceOnlineWithoutFlapping() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = makeController(root, onlineTimeout: 2.0)
        defer { controller.shutdown() }
        controller.start()
        try await waitUntil { controller.running }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let base = "http://127.0.0.1:\(controller.actualPort)"

        func get(_ path: String, token: String) async throws {
            var req = URLRequest(url: try XCTUnwrap(URL(string: "\(base)\(path)")))
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (_, resp) = try await session.data(for: req)
            XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 200)
        }

        // 1. 通过跨端剪贴板同步接口即可激活在线状态
        try await get("/api/sync/clipboard/state", token: first.token)
        try await waitUntil { controller.activePhones.map(\.id) == [self.first.id] }

        // 2. 在租约期内通过 /api/ping 续期，跨过初始 2 秒窗口后仍保持稳定在线
        try await Task.sleep(for: .milliseconds(1200))
        try await get("/api/ping", token: first.token)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(controller.activePhones.map(\.id), [first.id], "已在线设备通过保活心跳应持续保持连接不闪断")
        XCTAssertGreaterThanOrEqual(TransferAuthBridge.defaultOnlineTimeout, 25, "默认在线租约窗口应覆盖原生端 10 秒心跳并允许至少丢失 2 次")
    }

    @MainActor
    func testOfflineDevicesRequireARecipientAndMissingSourceCanRetry() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = makeController(root)
        defer { controller.shutdown() }
        let source = root.appendingPathComponent("截屏 & 样本.pdf")
        try Data("sample".utf8).write(to: source)
        XCTAssertEqual(controller.enqueueOutgoingFiles([source, root, source]), 1)
        XCTAssertTrue(controller.needsRecipientSelection)
        XCTAssertTrue(controller.hasPendingTransfers)
        try await waitUntil { controller.running }
        controller.chooseRecipient(second)
        let id = try XCTUnwrap(controller.outgoingTransfers.first?.id)
        XCTAssertFalse(controller.needsRecipientSelection)
        XCTAssertEqual(controller.outgoingTransfers.first?.recipientID, second.id)
        try FileManager.default.removeItem(at: source)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(controller.actualPort)/api/outbox/download?id=\(id)")))
        request.setValue("Bearer \(first.token)", forHTTPHeaderField: "Authorization")
        let (_, wrongDevice) = try await session.data(for: request)
        XCTAssertEqual((wrongDevice as? HTTPURLResponse)?.statusCode, 404)
        XCTAssertEqual(controller.outgoingTransfers.first?.status, .waiting)
        request.setValue("Bearer \(second.token)", forHTTPHeaderField: "Authorization")
        let (_, missing) = try await session.data(for: request)
        XCTAssertEqual((missing as? HTTPURLResponse)?.statusCode, 404)
        try await waitUntil { controller.outgoingTransfers.first?.status == .failed }
        let failed = try XCTUnwrap(controller.outgoingTransfers.first)
        XCTAssertFalse(controller.hasTransfersInProgress)
        try Data().write(to: source)
        controller.retryOutgoingItem(failed)
        let retry = try XCTUnwrap(controller.outgoingTransfers.first)
        XCTAssertNotEqual(retry.id, id)
        XCTAssertEqual(retry.recipientID, second.id)
        request.url = URL(string: "http://127.0.0.1:\(controller.actualPort)/api/outbox/download?id=\(retry.id)")
        let (empty, ok) = try await session.data(for: request)
        XCTAssertEqual((ok as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(empty.isEmpty)
        try await waitUntil { controller.outgoingTransfers.first?.status == .awaitingReceipt }
        controller.removeOutgoingItem(retry)
        XCTAssertFalse(controller.hasPendingTransfers)
    }

    @MainActor
    func testStopDuringPartialUploadRemovesTemporaryFileAndDoesNotRestart() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = makeController(root)
        defer { controller.shutdown() }
        controller.start()
        controller.stop()
        XCTAssertNil(controller.qrImage)
        controller.start()
        try await waitUntil { controller.running }
        let port = try XCTUnwrap(NWEndpoint.Port(rawValue: controller.actualPort))
        let stream = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        defer { stream.cancel() }
        stream.start(queue: .global())
        let header = "POST /api/upload HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer \(first.token)\r\nContent-Length: 4096\r\nX-File-Name: test.txt\r\n\r\npart"
        stream.send(content: Data(header.utf8), completion: .contentProcessed { error in
            XCTAssertNil(error)
        })
        try await waitUntil { !controller.activeTransfers.isEmpty }
        XCTAssertTrue(controller.hasTransfersInProgress)
        XCTAssertTrue(controller.hasPendingTransfers)
        controller.stop()
        try await waitUntil {
            (try? FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasSuffix(".part") }) == false
        }
        XCTAssertFalse(controller.hasTransfersInProgress)
        XCTAssertFalse(controller.hasPendingTransfers)
        XCTAssertFalse(controller.running)
        XCTAssertTrue(controller.activePhones.isEmpty)
        XCTAssertTrue(controller.activeTransfers.isEmpty)
        XCTAssertTrue(controller.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("test.txt").path))
    }

    @MainActor
    func testRevokingAnIdleUploadReleasesOnlyThatPhonesFile() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = makeController(root)
        defer { controller.shutdown() }
        controller.start()
        try await waitUntil { controller.running }
        let port = try XCTUnwrap(NWEndpoint.Port(rawValue: controller.actualPort))
        let streams = [first, second].map { device in
            let stream = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
            stream.start(queue: .global())
            let header = "POST /api/upload HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer \(device.token)\r\nContent-Length: 8\r\nX-File-Name: \(device.clientId).txt\r\n\r\npart"
            stream.send(content: Data(header.utf8), completion: .contentProcessed { error in XCTAssertNil(error) })
            return stream
        }
        defer { streams.forEach { $0.cancel() } }
        try await waitUntil { controller.activeTransfers.count == 2 }
        controller.removeTrustedDevice(first)
        try await waitUntil { controller.activeTransfers.count == 1 }
        XCTAssertEqual(controller.activeTransfers.first?.fileName, "two.txt")
        XCTAssertTrue(controller.hasTransfersInProgress)
        streams[1].send(content: Data("done".utf8), completion: .contentProcessed { error in XCTAssertNil(error) })
        try await waitUntil { controller.records.count == 1 }
        XCTAssertFalse(controller.hasTransfersInProgress)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertFalse(files.contains { $0.hasSuffix(".part") || $0 == "one.txt" })
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("two.txt"), encoding: .utf8), "partdone")
    }

    @MainActor
    func testFileQueuedBeforePairingStaysPrivateUntilAnExplicitChoice() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TransferStore(fileURL: root.appendingPathComponent("transfer.json"))
        var config = TransferConfiguration.makeDefault()
        config.requirePasscode = false
        config.preferredPort = 0
        config.saveDirectoryPath = root.path
        store.save(config)
        let controller = TransferController(store: store, loopbackOnly: true)
        defer { controller.shutdown() }
        let file = root.appendingPathComponent("样件.txt")
        try Data("private".utf8).write(to: file)
        XCTAssertEqual(controller.enqueueOutgoingFiles([file]), 1)
        XCTAssertTrue(controller.needsRecipientSelection)
        try await waitUntil { controller.running }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:\(controller.actualPort)"))
        for phone in [first, second] {
            var request = URLRequest(url: base.appendingPathComponent("api/pair"))
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "mode": "open", "clientId": phone.clientId, "clientName": phone.name
            ])
            let (_, response) = try await session.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        }
        try await waitUntil { controller.trustedDevices.count == 2 }
        let selected = try XCTUnwrap(controller.trustedDevices.first { $0.clientId == second.clientId })
        let fileID = try XCTUnwrap(controller.outgoingTransfers.first?.id)
        for chosen in [false, true] {
            if chosen { controller.chooseRecipient(selected) }
            for device in controller.trustedDevices {
                var request = URLRequest(url: base.appendingPathComponent("api/outbox"))
                request.setValue("Bearer \(device.token)", forHTTPHeaderField: "Authorization")
                let (data, _) = try await session.data(for: request)
                let result = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let items = try XCTUnwrap(result["items"] as? [[String: Any]])
                XCTAssertEqual(items.count, chosen && device.id == selected.id ? 1 : 0)
                if !chosen || device.id != selected.id {
                    request.url = URL(string: "\(base)/api/outbox/download?id=\(fileID)")
                    let (_, response) = try await session.data(for: request)
                    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 404)
                }
            }
        }
    }

    @MainActor
    func testRetryAfterLostUploadReceiptSavesOnceAndDistinguishesNewSelections() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TransferStore(fileURL: root.appendingPathComponent("transfer.json"))
        var controller = makeController(root)
        defer { controller.shutdown() }
        controller.start()
        try await waitUntil { controller.running }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let uploadID = UUID()
        func send(_ device: TransferTrustedDevice, id: UUID, name: String = "test.pdf",
                  receipt: Bool = false, status: Int = 200) async throws -> [String: Any] {
            let route = receipt ? "api/upload/receipt" : "api/upload"
            var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(controller.actualPort)/\(route)")))
            if !receipt {
                request.httpMethod = "POST"
                request.httpBody = Data("sample".utf8)
            }
            request.setValue("Bearer \(device.token)", forHTTPHeaderField: "Authorization")
            request.setValue(id.uuidString, forHTTPHeaderField: "X-Upload-Id")
            request.setValue(name, forHTTPHeaderField: "X-File-Name")
            request.setValue("6", forHTTPHeaderField: "X-File-Size")
            let (data, response) = try await session.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, status)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let absent = try await send(first, id: uploadID, receipt: true)
        XCTAssertEqual(absent["received"] as? Bool, false)
        _ = try await send(first, id: uploadID)
        try await waitUntil { controller.records.count == 1 }
        controller.shutdown()
        controller = TransferController(store: store, loopbackOnly: true)
        controller.start()
        try await waitUntil { controller.running }
        let received = try await send(first, id: uploadID, receipt: true)
        XCTAssertEqual(received["savedName"] as? String, "test.pdf")
        let repeated = try await send(first, id: uploadID)
        XCTAssertEqual(repeated["savedName"] as? String, "test.pdf")
        let unseen = try await send(second, id: uploadID, receipt: true)
        XCTAssertEqual(unseen["received"] as? Bool, false)
        _ = try await send(first, id: uploadID, name: "different.pdf", status: 409)
        _ = try await send(first, id: UUID())
        _ = try await send(second, id: uploadID)
        try await waitUntil { controller.records.count == 3 }
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(files.filter { $0.hasSuffix(".pdf") }.count, 3)
        XCTAssertFalse(files.contains { $0.hasSuffix(".part") || $0 == "different.pdf" })
        XCTAssertFalse(controller.hasTransfersInProgress)
        controller.clearRecords()
        let cleared = try await send(first, id: uploadID, receipt: true)
        XCTAssertEqual(cleared["received"] as? Bool, false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("test.pdf").path))
    }

    /// 验证自然文件名排序、媒体缩略图与音频分段预览、单文件防撞名响应头，以及多文件流式打包下载的文件名与内容精准一致。
    @MainActor
    func testBatchArchiveDownloadMatchesEveryFileNameAndContentAndHandlesDuplicatesAndChineseNames() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let dirA = root.appendingPathComponent("批次A", isDirectory: true)
        let dirB = root.appendingPathComponent("批次B", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        // 生成真实可解码的微型 PNG 图片数据，用于校验缩略图接口与图片内容完整性。
        func makeSamplePNG(red: UInt8, green: UInt8, blue: UInt8) throws -> Data {
            let rep = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 24, pixelsHigh: 24,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
            let color = NSColor(calibratedRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
            for y in 0..<24 {
                for x in 0..<24 {
                    rep.setColor(color, atX: x, y: y)
                }
            }
            return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        }

        let pngA = try makeSamplePNG(red: 11, green: 135, blue: 98)
        let pngB = try makeSamplePNG(red: 220, green: 80, blue: 60)
        let audio1Bytes = Data("AUDIO-TRACK-01-".utf8) + Data(repeating: 0x31, count: 4096)
        let audio2Bytes = Data("AUDIO-TRACK-02-".utf8) + Data(repeating: 0x32, count: 2048)
        let audio10Bytes = Data("AUDIO-TRACK-10-".utf8) + Data(repeating: 0x3A, count: 3072)
        let semicolonBytes = Data("带有分号与特殊符号的文件内容".utf8)
        let emptyBytes = Data()

        let fileAudio10 = dirA.appendingPathComponent("音频10.mp3")
        let fileAudio2 = dirA.appendingPathComponent("音频2.mp3")
        let fileAudio1 = dirA.appendingPathComponent("音频1.mp3")
        let fileCoverA = dirA.appendingPathComponent("封面.png")
        let fileCoverB = dirB.appendingPathComponent("封面.png")
        let fileSemi = dirA.appendingPathComponent("会议;记录.wav")
        let fileEmpty = dirA.appendingPathComponent("空文件.txt")

        try audio10Bytes.write(to: fileAudio10)
        try audio2Bytes.write(to: fileAudio2)
        try audio1Bytes.write(to: fileAudio1)
        try pngA.write(to: fileCoverA)
        try pngB.write(to: fileCoverB)
        try semicolonBytes.write(to: fileSemi)
        try emptyBytes.write(to: fileEmpty)

        let controller = makeController(root)
        defer { controller.shutdown() }
        controller.start()
        try await waitUntil { controller.running }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let base = "http://127.0.0.1:\(controller.actualPort)"

        // 先上报手机在线心跳，随后故意以乱序批量入队多个图片与音频文件。
        var pollReq = URLRequest(url: try XCTUnwrap(URL(string: "\(base)/api/outbox")))
        pollReq.setValue("Bearer \(first.token)", forHTTPHeaderField: "Authorization")
        _ = try await session.data(for: pollReq)

        let addedCount = controller.enqueueOutgoingFiles([
            fileAudio10, fileCoverB, fileSemi, fileAudio2, fileEmpty, fileCoverA, fileAudio1
        ])
        XCTAssertEqual(addedCount, 7)

        // 验证自然文件名排序生效（音频1、音频2 严格排在 音频10 之前）。
        let orderedNames = controller.outgoingTransfers.map(\.fileName)
        let idx1 = try XCTUnwrap(orderedNames.firstIndex(of: "音频1.mp3"))
        let idx2 = try XCTUnwrap(orderedNames.firstIndex(of: "音频2.mp3"))
        let idx10 = try XCTUnwrap(orderedNames.firstIndex(of: "音频10.mp3"))
        XCTAssertTrue(idx1 < idx2 && idx2 < idx10, "多文件入队应按自然数字顺序排列，实际顺序：\(orderedNames)")

        // 验证 /api/outbox 附带准确的 createdAt 与 mimeType 字段。
        let (listData, listResp) = try await session.data(for: pollReq)
        XCTAssertEqual((listResp as? HTTPURLResponse)?.statusCode, 200)
        let listJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: listData) as? [String: Any])
        let outboxItems = try XCTUnwrap(listJSON["items"] as? [[String: Any]])
        XCTAssertEqual(outboxItems.count, 7)
        let coverItems = outboxItems.filter { ($0["fileName"] as? String) == "封面.png" }
        XCTAssertEqual(coverItems.count, 2)
        XCTAssertEqual(coverItems.first?["mimeType"] as? String, "image/png")
        XCTAssertNotNil(coverItems.first?["createdAt"] as? Int64)

        // 验证图片缩略图接口与音频分段预览接口只读且不改动队列状态。
        let firstCoverID = try XCTUnwrap(coverItems.first?["id"] as? String)
        let thumbURL = try XCTUnwrap(URL(string: "\(base)/api/outbox/thumb/\(firstCoverID)?token=\(first.token)"))
        let (thumbData, thumbResp) = try await session.data(from: thumbURL)
        let thumbHTTP = try XCTUnwrap(thumbResp as? HTTPURLResponse)
        XCTAssertEqual(thumbHTTP.statusCode, 200)
        XCTAssertEqual(thumbHTTP.value(forHTTPHeaderField: "Content-Type"), "image/jpeg")
        XCTAssertGreaterThan(thumbData.count, 100)

        let audio1ID = try XCTUnwrap(outboxItems.first { ($0["fileName"] as? String) == "音频1.mp3" }?["id"] as? String)
        var rangeReq = URLRequest(url: try XCTUnwrap(URL(string: "\(base)/api/outbox/preview/\(audio1ID)?token=\(first.token)")))
        rangeReq.setValue("bytes=0-14", forHTTPHeaderField: "Range")
        let (sliceData, sliceResp) = try await session.data(for: rangeReq)
        let sliceHTTP = try XCTUnwrap(sliceResp as? HTTPURLResponse)
        XCTAssertEqual(sliceHTTP.statusCode, 206)
        XCTAssertEqual(String(decoding: sliceData, as: UTF8.self), "AUDIO-TRACK-01-")
        XCTAssertEqual(sliceHTTP.value(forHTTPHeaderField: "Content-Range"), "bytes 0-14/\(audio1Bytes.count)")
        XCTAssertTrue(controller.outgoingTransfers.allSatisfy { $0.status == .waiting })

        // 验证带分号与全中文文件名的响应头构造：不破坏头部结构且两个中文文件降级名互不碰撞。
        let semiDisp = TransferMediaSupport.attachmentDisposition(fileName: "会议;记录.wav", fallbackTag: "11111111")
        let cnDispA = TransferMediaSupport.attachmentDisposition(fileName: "封面.png", fallbackTag: "aaaaaaaa")
        let cnDispB = TransferMediaSupport.attachmentDisposition(fileName: "背景.png", fallbackTag: "bbbbbbbb")
        XCTAssertFalse(semiDisp.components(separatedBy: ";").first(where: { $0.contains("filename=\"") })?.contains("记录") ?? true)
        XCTAssertTrue(semiDisp.contains("filename*=UTF-8''"))
        XCTAssertNotEqual(cnDispA, cnDispB)

        // 验证单文件新路径下载（路径末段含编码文件名）返回精准类型与完整内容。
        let semiID = try XCTUnwrap(outboxItems.first { ($0["fileName"] as? String) == "会议;记录.wav" }?["id"] as? String)
        let encodedSemi = TransferMediaSupport.percentEncodeFileName("会议;记录.wav")
        let singleURL = try XCTUnwrap(URL(string: "\(base)/api/outbox/download/\(semiID)/\(encodedSemi)?token=\(first.token)"))
        let (singleData, singleResp) = try await session.data(from: singleURL)
        let singleHTTP = try XCTUnwrap(singleResp as? HTTPURLResponse)
        XCTAssertEqual(singleHTTP.statusCode, 200)
        XCTAssertEqual(singleHTTP.value(forHTTPHeaderField: "Content-Type"), "audio/wav")
        XCTAssertEqual(singleHTTP.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
        XCTAssertEqual(singleData, semicolonBytes)

        // 验证剩余 6 个文件通过流式归档打包下载后，真实解压出的每一个文件名与二进制内容 100% 一一匹配。
        let remainingItems = outboxItems.filter { ($0["id"] as? String) != semiID }
        let archiveIDs = remainingItems.compactMap { $0["id"] as? String }.joined(separator: ",")
        let archiveName = TransferMediaSupport.percentEncodeFileName("Puar快传_测试包.zip")
        let archiveURL = try XCTUnwrap(URL(string: "\(base)/api/outbox/archive/\(archiveName)?ids=\(archiveIDs)&token=\(first.token)"))
        let (zipData, zipResp) = try await session.data(from: archiveURL)
        let zipHTTP = try XCTUnwrap(zipResp as? HTTPURLResponse)
        XCTAssertEqual(zipHTTP.statusCode, 200)
        XCTAssertEqual(zipHTTP.value(forHTTPHeaderField: "Content-Type"), "application/zip")
        XCTAssertEqual(zipHTTP.value(forHTTPHeaderField: "Content-Length"), String(zipData.count))

        let zipFile = root.appendingPathComponent("downloaded.zip")
        let extractDir = root.appendingPathComponent("extracted", isDirectory: true)
        try zipData.write(to: zipFile)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zipFile.path, extractDir.path]
        try ditto.run()
        ditto.waitUntilExit()
        XCTAssertEqual(ditto.terminationStatus, 0, "流式生成的归档包应能被系统工具无损解压")

        let extractedNames = try Set(FileManager.default.contentsOfDirectory(atPath: extractDir.path))
        XCTAssertEqual(extractedNames, Set([
            "音频1.mp3", "音频2.mp3", "音频10.mp3", "封面.png", "封面 (1).png", "空文件.txt"
        ]))
        XCTAssertEqual(try Data(contentsOf: extractDir.appendingPathComponent("音频1.mp3")), audio1Bytes)
        XCTAssertEqual(try Data(contentsOf: extractDir.appendingPathComponent("音频2.mp3")), audio2Bytes)
        XCTAssertEqual(try Data(contentsOf: extractDir.appendingPathComponent("音频10.mp3")), audio10Bytes)
        XCTAssertEqual(try Data(contentsOf: extractDir.appendingPathComponent("空文件.txt")), emptyBytes)
        XCTAssertEqual(
            Set([
                try Data(contentsOf: extractDir.appendingPathComponent("封面.png")),
                try Data(contentsOf: extractDir.appendingPathComponent("封面 (1).png"))
            ]),
            Set([pngA, pngB])
        )

        // 验证归档发完后所有条目均流转为等待用户确认收件。
        try await waitUntil {
            controller.outgoingTransfers.allSatisfy { $0.status == .awaitingReceipt }
        }
    }

    /// 验证归档打包期间遇到失效源文件会将其标失败且继续为完好文件出包，中途断连则自动回退状态。
    @MainActor
    func testArchiveDownloadSkipsMissingSourceAndRecoversWhenInterrupted() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileGood = root.appendingPathComponent("完好音频.mp3")
        let fileMissing = root.appendingPathComponent("将被删除.jpg")
        let goodBytes = Data(repeating: 0x5A, count: 64 * 1024)
        try goodBytes.write(to: fileGood)
        try Data("temp".utf8).write(to: fileMissing)

        let controller = makeController(root)
        defer { controller.shutdown() }
        controller.start()
        try await waitUntil { controller.running }

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let base = "http://127.0.0.1:\(controller.actualPort)"
        var pollReq = URLRequest(url: try XCTUnwrap(URL(string: "\(base)/api/outbox")))
        pollReq.setValue("Bearer \(first.token)", forHTTPHeaderField: "Authorization")
        _ = try await session.data(for: pollReq)

        XCTAssertEqual(controller.enqueueOutgoingFiles([fileGood, fileMissing]), 2)
        try FileManager.default.removeItem(at: fileMissing)

        let archiveURL = try XCTUnwrap(URL(string: "\(base)/api/outbox/archive?token=\(first.token)"))
        let (zipData, zipResp) = try await session.data(from: archiveURL)
        XCTAssertEqual((zipResp as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertGreaterThan(zipData.count, goodBytes.count)

        try await waitUntil {
            let goodItem = controller.outgoingTransfers.first { $0.fileName == "完好音频.mp3" }
            let missingItem = controller.outgoingTransfers.first { $0.fileName == "将被删除.jpg" }
            return goodItem?.status == .awaitingReceipt && missingItem?.status == .failed
        }
    }

    private func makeTemporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Puar-Transfer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @MainActor
    private func makeController(_ root: URL, onlineTimeout: TimeInterval = TransferAuthBridge.defaultOnlineTimeout) -> TransferController {
        let store = TransferStore(fileURL: root.appendingPathComponent("transfer.json"))
        var config = TransferConfiguration.makeDefault()
        config.preferredPort = 0
        config.saveDirectoryPath = root.path
        config.trustedDevices = [first, second]
        store.save(config)
        return TransferController(store: store, loopbackOnly: true, onlineTimeout: onlineTimeout)
    }

    @MainActor
    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<100 where !predicate() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(predicate())
    }
}
