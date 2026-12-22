import Darwin
import Foundation
import XCTest
@testable import Shoubian

final class ProxyReliabilityAndLogTests: XCTestCase {
    private var watcher: URL {
        if let path = ProcessInfo.processInfo.environment["SHOUBIAN_TEST_APP"] { return URL(fileURLWithPath: path) }
        return Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Puar")
    }

    func testFileLoggerWritesRedactedEntriesAndRotatesArchives() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("puar-log-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }

        let logger = AppFileLogger(directory: dir, fileName: "app.log", maxFileBytes: 4096, maxArchives: 2, mirrorToOSLog: false)
        logger.log(.info, category: "Proxy",
                   "订阅测试 https://example.com/sub?token=mySecretToken123&password=rawPass",
                   metadata: ["auth": "Bearer top_secret_bearer_value", "secret": "hidden123"],
                   sync: true)

        let firstContent = try String(contentsOf: logger.fileURL, encoding: .utf8)
        XCTAssertTrue(firstContent.contains("[INFO] [Proxy]"))
        XCTAssertFalse(firstContent.contains("mySecretToken123"))
        XCTAssertFalse(firstContent.contains("rawPass"))
        XCTAssertFalse(firstContent.contains("top_secret_bearer_value"))
        XCTAssertFalse(firstContent.contains("hidden123"))
        XCTAssertTrue(firstContent.contains("Bearer ***"))

        // 写入足够多的日志触发至少两轮轮转，验证只保留最多 2 份归档。
        let payload = String(repeating: "A", count: 600)
        for index in 0..<20 {
            logger.log(.info, category: "Rotate", "第 \(index) 条 \(payload)", sync: true)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("app.log").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("app.1.log").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("app.2.log").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("app.3.log").path))
        // 验证批量外部进程日志写入与删除文件后的自动句柄重建恢复。
        logger.appendProcessLines(["", "level=warning msg=line-1", "level=error msg=Bearer secretBatchToken"], source: "mihomo-tun")
        logger.flush()
        let batchContent = try String(contentsOf: logger.fileURL, encoding: .utf8)
        XCTAssertTrue(batchContent.contains("[mihomo-tun] level=warning msg=line-1"))
        XCTAssertTrue(batchContent.contains("[mihomo-tun] level=error msg=Bearer ***"))
        XCTAssertFalse(batchContent.contains("secretBatchToken"))

        try FileManager.default.removeItem(at: logger.fileURL)
        logger.log(.info, category: "Recover", "文件被移除后自动重建", sync: true)
        let recovered = try String(contentsOf: logger.fileURL, encoding: .utf8)
        XCTAssertTrue(recovered.contains("文件被移除后自动重建"))
    }

    func testRelayCoreConfigRespectsConfigurableLogLevel() throws {
        let defaultConfig = RelayCoreConfig(library: RelayLibrary(), route: .rule, port: 17893, controller: 19843, token: "test")
        let defaultObject = try XCTUnwrap(JSONSerialization.jsonObject(with: defaultConfig.data()) as? [String: Any])
        XCTAssertEqual(defaultObject["log-level"] as? String, "warning")

        let infoConfig = RelayCoreConfig(library: RelayLibrary(), route: .rule, port: 17893, controller: 19843,
                                         token: "test", tun: false, logLevel: .info)
        let infoObject = try XCTUnwrap(JSONSerialization.jsonObject(with: infoConfig.data()) as? [String: Any])
        XCTAssertEqual(infoObject["log-level"] as? String, "info")

        let debugConfig = RelayCoreConfig(library: RelayLibrary(), route: .rule, port: 17893, controller: 19843,
                                          token: "test", tun: true, logLevel: .debug)
        let debugObject = try XCTUnwrap(JSONSerialization.jsonObject(with: debugConfig.data()) as? [String: Any])
        XCTAssertEqual(debugObject["log-level"] as? String, "debug")
    }

    func testHelperDaemonEndToEndProxyAndTunLifecycleAndPeerRejection() async throws {
        let fm = FileManager.default
        let shortId = String(UUID().uuidString.prefix(8))
        let root = URL(fileURLWithPath: "/tmp/puar-ht-\(shortId)", isDirectory: true)
        try RelayFiles.privateDirectory(root)
        defer { try? fm.removeItem(at: root) }

        let socketPath = root.appendingPathComponent("h.sock").path
        let helperLog = AppFileLogger(directory: root, fileName: "helper.log", mirrorToOSLog: false)
        let coreLog = AppFileLogger(directory: root, fileName: "mihomo.log", mirrorToOSLog: false)

        final class HelperTestBox: @unchecked Sendable {
            private let lock = NSLock()
            var allowPeer = true
            var activeProxyPort: Int?
            func with<T>(_ body: (HelperTestBox) -> T) -> T {
                lock.lock()
                defer { lock.unlock() }
                return body(self)
            }
        }
        let box = HelperTestBox()

        let daemon = RelayHelperDaemon(
            socketPath: socketPath,
            helperLogger: helperLog,
            coreLogger: coreLog,
            requireRootOwnershipCheck: false,
            verifyPeer: { _ in
                let ok = box.with { $0.allowPeer }
                if !ok { throw RelayError("拒绝未授权调用方") }
            },
            setProxyHandler: { service, port in
                box.with { $0.activeProxyPort = port }
                return try RelayJournal(service: service, current: [:], port: port).data()
            },
            restoreProxyHandler: { _, data, _ in
                _ = try RelayJournal(data: data)
                box.with { $0.activeProxyPort = nil }
            }
        )
        try daemon.startListening()
        let serverTask = DispatchQueue.global(qos: .userInitiated)
        serverTask.async { daemon.acceptLoop() }
        defer { daemon.stop() }

        let client = RelayHelperClient(socketPath: socketPath, plistPath: root.appendingPathComponent("none.plist").path,
                                       binaryPath: root.appendingPathComponent("none.bin").path)
        XCTAssertTrue(client.status().isReady)

        // 1. 验证系统代理设置与恢复可走免弹窗 RPC 闭环。
        let journalData = try client.setSystemProxy(service: "SVC-1", port: 17893)
        XCTAssertEqual(box.with { $0.activeProxyPort }, 17893)
        try client.restoreSystemProxy(service: "SVC-1", journalData: journalData, force: false)
        XCTAssertNil(box.with { $0.activeProxyPort })

        // 2. 验证非法会话目录与非 Mach-O 核心会被安全校验拦截。
        let badDir = root.appendingPathComponent("not-a-session")
        try RelayFiles.store(Data(), at: badDir.appendingPathComponent("config.json"))
        XCTAssertThrowsError(try client.startTun(corePath: "/bin/sleep", directory: badDir.path))

        let sessionDir = root.appendingPathComponent("session-" + UUID().uuidString)
        try RelayFiles.store(Data("{}".utf8), at: sessionDir.appendingPathComponent("config.json"))
        let scriptCore = root.appendingPathComponent("fake-script")
        try Data("#!/bin/sh\nsleep 5\n".utf8).write(to: scriptCore)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptCore.path)
        XCTAssertThrowsError(try client.startTun(corePath: scriptCore.path, directory: sessionDir.path))

        // 3. 使用真实 Mach-O 二进制验证 TUN 进程拉起、状态查询、主动停止与日志落盘。
        let started = try client.startTun(corePath: "/bin/cat", directory: sessionDir.path, parentPid: getpid())
        XCTAssertGreaterThan(started.pid, 1)
        try await Task.sleep(for: .milliseconds(150))
        try client.stopTun(sessionId: started.sessionId)
        let statusAfterStop = try client.tunStatus(sessionId: started.sessionId)
        XCTAssertFalse(statusAfterStop.running)

        // 4. 验证未授权对端会被拒绝。
        box.with { $0.allowPeer = false }
        XCTAssertThrowsError(try client.setSystemProxy(service: "SVC-1", port: 17893))
        XCTAssertFalse(client.status().isReady)

        helperLog.flush()
        let logText = try String(contentsOf: helperLog.fileURL, encoding: .utf8)
        XCTAssertTrue(logText.contains("特权代理助手已开始监听"))
        XCTAssertTrue(logText.contains("已通过特权服务设置系统代理"))
        XCTAssertTrue(logText.contains("已通过特权服务恢复系统代理"))
    }

    func testCoreWatchPersistsCoreOutputAndExitReasonToLogFile() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("puar-cw-log-" + UUID().uuidString)
        let logDir = root.appendingPathComponent("logs")
        let sessionDir = root.appendingPathComponent("session-" + UUID().uuidString)
        try RelayFiles.store(Data("{}".utf8), at: sessionDir.appendingPathComponent("config.json"))
        defer { try? fm.removeItem(at: root) }

        let fakeCore = root.appendingPathComponent("echo-core")
        try Data("""
        #!/bin/sh
        echo "level=info msg=fake-tun-started"
        echo "level=error msg=simulated-crash-detail" >&2
        sleep 0.2
        exit 7
        """.utf8).write(to: fakeCore)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeCore.path)

        let watch = Process()
        watch.executableURL = watcher
        watch.arguments = ["--watch-core", fakeCore.path, sessionDir.path, String(getpid())]
        var env = ProcessInfo.processInfo.environment
        env[CoreWatch.logDirectoryEnvKey] = logDir.path
        watch.environment = env
        watch.standardInput = FileHandle.nullDevice
        watch.standardOutput = FileHandle.nullDevice
        watch.standardError = FileHandle.nullDevice
        try watch.run()
        for _ in 0..<80 where watch.isRunning {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(watch.isRunning)
        XCTAssertEqual(watch.terminationStatus, 7)

        let coreLogText = try String(contentsOf: logDir.appendingPathComponent("mihomo.log"), encoding: .utf8)
        XCTAssertTrue(coreLogText.contains("fake-tun-started"))
        XCTAssertTrue(coreLogText.contains("simulated-crash-detail"))
        XCTAssertTrue(coreLogText.contains("core_exited_unexpectedly"))
        XCTAssertTrue(coreLogText.contains("status=7"))
    }

    func testRelayAPISeparatesProbeSessionFromControlSession() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TransientControlFixture.self]
        TransientControlFixture.reset()
        let api = RelayAPI(port: 19001, token: "fixture", configuration: config)
        defer { api.invalidateAndCancel() }

        XCTAssertFalse(api.session === api.probeSession)
        // 验证控制通道超时已提升至 10 秒，避免网络瞬断或高负载误超时。
        XCTAssertEqual(api.session.configuration.timeoutIntervalForRequest, 10)
        // 验证探测与控制通道均能正常继承自定义 URLProtocol 配置。
        let version = try await api.request("/version")
        XCTAssertEqual(version["meta"] as? Bool, true)
        let probe = await api.measure(id: "ok", url: RelayAPI.defaultProbeURL, timeout: 10)
        XCTAssertEqual(probe, .measured(42))
    }

    func testRequestTrafficTotalsExtractsTopLevelCountersWithoutFullParse() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TransientControlFixture.self]
        TransientControlFixture.reset()
        let api = RelayAPI(port: 19002, token: "fixture", configuration: config)
        defer { api.invalidateAndCancel() }
        let totals = try await api.requestTrafficTotals(deadline: 5)
        XCTAssertEqual(totals.upload, 123456789)
        XCTAssertEqual(totals.download, 9876543210)
    }

    func testLaunchDaemonPlistIsValidPropertyList() throws {
        let xml = RelayHelperClient.launchDaemonPlist(binaryPath: RelayHelperProtocol.binaryPath)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as? [String: Any])
        XCTAssertEqual(plist["Label"] as? String, RelayHelperProtocol.label)
        XCTAssertEqual(plist["ProgramArguments"] as? [String], [RelayHelperProtocol.binaryPath, "--helper-daemon"])
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plist["KeepAlive"] as? Bool, true)
    }
}

private final class TransientControlFixture: URLProtocol {
    private static let lock = NSLock()
    private static var count = 0
    static func reset() { lock.withLock { count = 0 } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        Self.lock.withLock { Self.count += 1 }
        let body: String
        if url.path == "/version" {
            body = #"{"meta":true}"#
        } else if url.path == "/connections" {
            body = #"{"connections":[{"id":"a","upload":999,"download":888,"metadata":{"uploadTotal":11,"downloadTotal":22,"note":"\"uploadTotal\":1"}}],"downloadTotal": 9876543210,"uploadTotal":123456789}"#
        } else {
            body = #"{"delay":42}"#
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
