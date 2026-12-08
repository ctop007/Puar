import Darwin
import XCTest
@testable import Shoubian

final class ProxyTunTests: XCTestCase {
    private var watcher: URL {
        if let path = ProcessInfo.processInfo.environment["SHOUBIAN_TEST_APP"] { return URL(fileURLWithPath: path) }
        return Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Puar")
    }

    private func installedCore() throws -> String {
        let path = ProxyController.availableCore(saved: ProcessInfo.processInfo.environment["SHOUBIAN_TEST_MIHOMO"])
        if path.isEmpty { throw XCTSkip("需要已安装的本机 Mihomo 核心。") }
        return path
    }

    func testTunConfigUsesFakeIPAndPassesInstalledMihomoValidation() throws {
        var config = RelayCoreConfig(library: RelayLibrary(), route: .direct, port: 17893, controller: 19843, token: "test")
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: config.data()) as? [String: Any])
        XCTAssertNil(plain["tun"]); XCTAssertNil(plain["dns"]); XCTAssertNil(plain["sniffer"])
        config.tun = true
        let data = try config.data(), object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let tun = try XCTUnwrap(object["tun"] as? [String: Any]), dns = try XCTUnwrap(object["dns"] as? [String: Any])
        for key in ["enable", "auto-route", "strict-route", "auto-detect-interface"] { XCTAssertEqual(tun[key] as? Bool, true, key) }
        XCTAssertEqual(tun["stack"] as? String, "mixed")
        XCTAssertEqual(tun["dns-mode"] as? String, "native")
        XCTAssertEqual(tun["dns-hijack"] as? [String], ["any:53", "tcp://any:53"])
        XCTAssertEqual(dns["enable"] as? Bool, true); XCTAssertEqual(dns["enhanced-mode"] as? String, "fake-ip")
        XCTAssertEqual(dns["fake-ip-range"] as? String, "198.19.0.1/16")
        XCTAssertTrue((dns["fake-ip-filter"] as? [String])?.contains("*.local") == true)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try RelayFiles.store(data, at: dir.appendingPathComponent("config.json"))
        // 执行真实核心的版本检查和配置校验，不启动监听、不改变宿主路由。
        try ProxyController.validateCore(installedCore(), directory: dir)
    }

    @MainActor func testWatcherReapsOnStopParentExitAndSignals() async throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try RelayFiles.privateDirectory(root)
        defer { try? fm.removeItem(at: root) }
        let core = root.appendingPathComponent("test-core")
        try Data("""
        #!/bin/sh
        if [ -f "$2/ignore-term" ]; then trap '' TERM; fi
        printf '%s' "$$" > "$2/pid.tmp" && /bin/mv "$2/pid.tmp" "$2/pid"
        exec /bin/sleep 20
        """.utf8).write(to: core)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: core.path)
        for trigger in ["stop", "parent", "term", "int"] {
            let dir = root.appendingPathComponent("session-" + UUID().uuidString)
            try RelayFiles.store(Data(), at: dir.appendingPathComponent("config.json"))
            if trigger == "int" { try Data().write(to: dir.appendingPathComponent("ignore-term")) }
            let parent = Process(), watch = Process()
            parent.executableURL = URL(fileURLWithPath: "/bin/sleep"); parent.arguments = ["20"]
            try parent.run()
            defer { if parent.isRunning { parent.terminate() } }
            watch.executableURL = watcher; watch.arguments = ["--watch-core", core.path, dir.path, String(parent.processIdentifier)]
            try watch.run()
            defer { if watch.isRunning { watch.terminate() } }
            let pidFile = dir.appendingPathComponent("pid")
            for _ in 0..<100 where !fm.fileExists(atPath: pidFile.path) { try await Task.sleep(for: .milliseconds(30)) }
            let pid = try XCTUnwrap(pid_t(String(contentsOf: pidFile, encoding: .utf8)))
            switch trigger {
            case "stop": try Data().write(to: dir.appendingPathComponent("stop"))
            case "parent": parent.terminate()
            case "term": watch.terminate()
            default: XCTAssertEqual(kill(watch.processIdentifier, SIGINT), 0)
            }
            for _ in 0..<120 where watch.isRunning { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertFalse(watch.isRunning, trigger)
            if !watch.isRunning { XCTAssertEqual(watch.terminationStatus, trigger == "int" ? SIGKILL : SIGTERM, trigger) }
            XCTAssertTrue(CoreWatch.exited(pid), trigger); XCTAssertFalse(fm.fileExists(atPath: dir.path), trigger)
        }
    }

    @MainActor func testCancelledTunSwitchRestoresSystemAndAllowsReconnect() async throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let domain = "relay-tun-test." + UUID().uuidString, prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain); try? fm.removeItem(at: root) }
        let port = try relayLoopbackPort()
        prefs.set(try installedCore(), forKey: "relay.core"); prefs.set(port, forKey: "relay.port")
        prefs.set(RelayRoute.direct.rawValue, forKey: "relay.route")
        var systemPort: Int?, prompts = 0
        var settings = RelaySystemSettings(pending: { systemPort != nil }, enable: { systemPort = $0 }, restore: { _ in systemPort = nil }, checkOwnership: {})
        settings.authorizeTun = { _, args in
            prompts += 1; XCTAssertNil(systemPort); XCTAssertEqual(args.last, String(getpid()))
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/printf"); p.arguments = ["cancelled"]; return p
        }
        let model = ProxyController(defaults: prefs, sessionsRoot: root, watchExecutable: watcher, systemSettings: settings)
        defer { model.shutdown() }
        func settle() async throws {
            for _ in 0..<200 where model.starting || model.applying { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertFalse(model.starting); XCTAssertFalse(model.applying)
        }
        model.changeAccess(.tun); XCTAssertEqual(prefs.string(forKey: "relay.access"), RelayAccess.tun.rawValue)
        model.changeAccess(.system); model.start(); try await settle()
        XCTAssertTrue(model.active, model.status); XCTAssertEqual(systemPort, port)
        model.changeAccess(.tun); try await settle()
        XCTAssertEqual(prompts, 1); XCTAssertFalse(model.active); XCTAssertNil(systemPort)
        XCTAssertEqual(model.access, .system); XCTAssertTrue(model.accessError?.contains("已取消管理员授权") == true)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).isEmpty); XCTAssertEqual(try relayLoopbackPort(port), port)
        model.changeAccess(.local); model.start(); try await settle()
        XCTAssertTrue(model.active, model.status); XCTAssertNil(model.accessError)
    }
}
