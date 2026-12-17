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
        let controller = makeController(root)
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
        try await Task.sleep(for: .seconds(5.2))
        XCTAssertEqual(controller.enqueueOutgoingFiles([file]), 1)
        XCTAssertFalse(controller.lastBatchAssigned)
        XCTAssertNil(controller.outgoingTransfers.first?.recipientID)
        XCTAssertTrue(controller.activePhones.isEmpty)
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

    private func makeTemporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Puar-Transfer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @MainActor
    private func makeController(_ root: URL) -> TransferController {
        let store = TransferStore(fileURL: root.appendingPathComponent("transfer.json"))
        var config = TransferConfiguration.makeDefault()
        config.preferredPort = 0
        config.saveDirectoryPath = root.path
        config.trustedDevices = [first, second]
        store.save(config)
        return TransferController(store: store, loopbackOnly: true)
    }

    @MainActor
    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<100 where !predicate() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(predicate())
    }
}
